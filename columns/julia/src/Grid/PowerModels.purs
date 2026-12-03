-- | The solver the Julia column supplies: PowerModels.jl, behind two foreign
-- | calls.
-- |
-- | - `readCaseImpl`: `PowerModels.parse_file` on a MATPOWER file, the case
-- |   as written (MW, not per unit).
-- | - `powerFlowImpl`: an AC power flow (`compute_ac_pf`) at an operating
-- |   point given as a PowerModels data update, to a stated tolerance, and
-- |   the branch flows (`calc_branch_flow_ac`) at its solution.
-- |
-- | Everything else is here, in PureScript, and so inside the checks: what
-- | the case's tables mean in `Grid.Solver`'s (pandapower's) terms, the
-- | operating point in PowerModels' terms, which buses are cut off from the
-- | slack, and how PowerModels' answer reads as pandapower's (a line's
-- | loading from its flows and its `max_i_ka`, what a dead bus or an open
-- | line reports). So is N-1: PowerModels has no contingency analysis, so
-- | `sweep` is a loop here, one power flow per outage.
-- |
-- | The network is `columns/julia/case/case30.m`, pandapower's own case30
-- | exported once (`columns/julia/case/export.py`), so both columns solve
-- | the same network.
module Grid.PowerModels
  ( makeSolver
  ) where

import Prelude

import Data.Argonaut.Core (Json, fromNumber, fromObject)
import Data.Array (catMaybes, elem, filter, find, mapWithIndex, sortWith)
import Data.Array as Array
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Compat as CAC
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..))
import Data.Map as Map
import Data.Maybe (Maybe(..), maybe)
import Data.Newtype (unwrap)
import Data.Number (pi, sqrt)
import Data.Set as Set
import Data.Traversable (for)
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Exception (throw)
import Effect.Ref as Ref
import Effect.Uncurried (EffectFn1, EffectFn3, runEffectFn1, runEffectFn3)
import Foreign.Object (Object)
import Foreign.Object as Object
import Grid.Graph (adjacencyFrom, reachableFrom)
import Grid.Solver (CaseData, Flows, Solver, SolveResult, SolveSpec)
import Grid.Types (BranchKind(..), BusId(..), CaseName)

foreign import readCaseImpl :: EffectFn1 String Json

foreign import powerFlowImpl :: EffectFn3 String Json Number Json

-- | A case as PowerModels reads it, keeping what the translation needs.
-- | The export (`case/export.py`) numbers a pandapower bus `i` as MATPOWER
-- | bus `i + 1`, writes the line table in order with each line's
-- | pandapower index and `max_i_ka`, and the external grid and the
-- | generator table as generator rows that say which they are.
type PowerModelsCase =
  { file :: String
  , baseMva :: Number
  , buses :: Array PmBus
  , branches :: Array PmBranch
  , loads :: Array PmLoad
  , gens :: Array PmGen
  }

type PmBus = { id :: Int, busType :: Int, baseKv :: Number, name :: String }

type PmBranch =
  { id :: Int, fromBus :: Int, toBus :: Int, inService :: Boolean, line :: Int, maxCurrentKa :: Number }

type PmLoad = { id :: Int, bus :: Int, pMw :: Number, qMvar :: Number, inService :: Boolean }

-- | `table` is 1 for pandapower's external grid, 2 for its generator table.
type PmGen =
  { id :: Int, bus :: Int, pMw :: Number, minPMw :: Number, maxPMw :: Number, inService :: Boolean, table :: Int, index :: Int }

externalGridTable :: Int
externalGridTable = 1

generatorTable :: Int
generatorTable = 2

-- | PowerModels' own field names, decoded.
rawCodec :: CA.JsonCodec
  { baseMVA :: Number
  , bus :: Object { bus_i :: Int, bus_type :: Int, base_kv :: Number, name :: String }
  , branch :: Object
      { index :: Int, f_bus :: Int, t_bus :: Int, br_status :: Int, pandapower_index :: Int, max_i_ka :: Number, transformer :: Boolean }
  , load :: Object { index :: Int, load_bus :: Int, pd :: Number, qd :: Number, status :: Int }
  , gen :: Object
      { index :: Int
      , gen_bus :: Int
      , pg :: Number
      , pmin :: Number
      , pmax :: Number
      , gen_status :: Int
      , pandapower_table :: Int
      , pandapower_index :: Int
      }
  }
rawCodec = CAR.object "PowerModelsData"
  { baseMVA: CA.number
  , bus: CAC.foreignObject (CAR.object "bus" { bus_i: CA.int, bus_type: CA.int, base_kv: CA.number, name: CA.string })
  , branch: CAC.foreignObject
      ( CAR.object "branch"
          { index: CA.int, f_bus: CA.int, t_bus: CA.int, br_status: CA.int, pandapower_index: CA.int, max_i_ka: CA.number, transformer: CA.boolean }
      )
  , load: CAC.foreignObject (CAR.object "load" { index: CA.int, load_bus: CA.int, pd: CA.number, qd: CA.number, status: CA.int })
  , gen: CAC.foreignObject
      ( CAR.object "gen"
          { index: CA.int
          , gen_bus: CA.int
          , pg: CA.number
          , pmin: CA.number
          , pmax: CA.number
          , gen_status: CA.int
          , pandapower_table: CA.int
          , pandapower_index: CA.int
          }
      )
  }

-- | Read a case file. A file the export did not write (no pandapower
-- | numbering, or a transformer, which the translation does not handle)
-- | stops the program.
readCase :: String -> Effect PowerModelsCase
readCase file = do
  json <- runEffectFn1 readCaseImpl file
  case CA.decode rawCodec json of
    Left err -> throw ("PowerModels' reading of " <> file <> " does not decode: " <> CA.printJsonDecodeError err)
    Right raw -> do
      let
        branches = sortWith _.id (map (\b -> { id: b.index, fromBus: b.f_bus, toBus: b.t_bus, inService: b.br_status /= 0, line: b.pandapower_index, maxCurrentKa: b.max_i_ka }) (Object.values raw.branch))
      when (Array.any _.transformer (Object.values raw.branch)) (throw (file <> ": transformers are not translated"))
      pure
        { file
        , baseMva: raw.baseMVA
        , buses: sortWith _.id (map (\b -> { id: b.bus_i, busType: b.bus_type, baseKv: b.base_kv, name: b.name }) (Object.values raw.bus))
        , branches
        , loads: sortWith _.id (map (\l -> { id: l.index, bus: l.load_bus, pMw: l.pd, qMvar: l.qd, inService: l.status /= 0 }) (Object.values raw.load))
        , gens: sortWith _.id
            ( map
                ( \g ->
                    { id: g.index, bus: g.gen_bus, pMw: g.pg, minPMw: g.pmin, maxPMw: g.pmax, inService: g.gen_status /= 0, table: g.pandapower_table, index: g.pandapower_index }
                )
                (Object.values raw.gen)
            )
        }

busIdOf :: Int -> BusId
busIdOf matpowerBus = BusId (matpowerBus - 1)

-- | The case in `Grid.Solver`'s terms, which are pandapower's: lines by
-- | their pandapower index, PowerModels' loads in its order (one a bus, in
-- | bus order, which is pandapower's load table), the generator rows split
-- | into the generator table and the external grid.
describeCase :: CaseName -> PowerModelsCase -> CaseData
describeCase name pm =
  { name
  , baseMva: pm.baseMva
  , buses: map (\b -> { index: busIdOf b.id, name: Just b.name, nominalKv: b.baseKv }) pm.buses
  , lines: map
      (\b -> { index: b.line, fromBus: busIdOf b.fromBus, toBus: busIdOf b.toBus, maxCurrentKa: Just b.maxCurrentKa, inService: b.inService })
      (sortWith _.line pm.branches)
  , transformers: []
  , loads: mapWithIndex (\k l -> { index: k, bus: busIdOf l.bus, pMw: l.pMw, qMvar: l.qMvar, inService: l.inService }) pm.loads
  , generators: map
      (\g -> { index: g.index, bus: busIdOf g.bus, pMw: g.pMw, minPMw: Just g.minPMw, maxPMw: Just g.maxPMw, inService: g.inService })
      (sortWith _.index (filter (\g -> g.table == generatorTable) pm.gens))
  , externalGrids: map
      (\g -> { index: g.index, bus: busIdOf g.bus, inService: g.inService })
      (sortWith _.index (filter (\g -> g.table == externalGridTable) pm.gens))
  }

-- | The buses with a path to an in-service external grid over the branches
-- | that are closed: what pandapower solves. pandapower leaves every other
-- | bus without a result; PowerModels must be told (bus type 4), or it
-- | tries to solve an island with no slack.
energisedBuses :: PowerModelsCase -> SolveSpec -> Set.Set Int
energisedBuses pm spec = Set.map (\(BusId b) -> b + 1) (reachableFrom adjacency slacks)
  where
  closed b = b.inService && not (isOut b)
  isOut b = elem { kind: Line, index: b.line } spec.branchesOut
  adjacency = adjacencyFrom (map (busIdOf <<< _.id) pm.buses)
    (map (\b -> { from: busIdOf b.fromBus, to: busIdOf b.toBus }) (filter closed pm.branches))
  slacks = map (busIdOf <<< _.bus) (filter (\g -> g.table == externalGridTable && g.inService) pm.gens)

-- | The operating point as an update to PowerModels' data (its
-- | `update_data!` shape, per unit): each load, each generator set-point,
-- | the branches out, and the buses cut off.
powerFlowRequest :: PowerModelsCase -> Set.Set Int -> SolveSpec -> Json
powerFlowRequest pm live spec = fromObject (Object.fromFoldable
  [ Tuple "load" (table (catMaybes (map loadUpdate spec.loads)))
  , Tuple "gen" (table (catMaybes (map genUpdate spec.generators)))
  , Tuple "branch" (table (catMaybes (map branchUpdate spec.branchesOut)))
  , Tuple "bus" (table (map (\b -> Tuple b.id (obj [ Tuple "bus_type" (fromNumber 4.0) ])) (filter (\b -> not (Set.member b.id live)) pm.buses)))
  ])
  where
  perUnit x = x / pm.baseMva
  table rows = fromObject (Object.fromFoldable (map (\(Tuple k v) -> Tuple (show k) v) rows))
  obj fields = fromObject (Object.fromFoldable fields)
  loadUpdate l = do
    load <- Array.index pm.loads l.index
    pure (Tuple load.id (obj [ Tuple "pd" (fromNumber (perUnit l.pMw)), Tuple "qd" (fromNumber (perUnit l.qMvar)), Tuple "status" (fromNumber (if l.inService then 1.0 else 0.0)) ]))
  genUpdate g = do
    gen <- find (\x -> x.table == generatorTable && x.index == g.index) pm.gens
    pure (Tuple gen.id (obj [ Tuple "pg" (fromNumber (perUnit g.pMw)) ]))
  branchUpdate b = case b.kind of
    Line -> do
      branch <- find (\x -> x.line == b.index) pm.branches
      pure (Tuple branch.id (obj [ Tuple "br_status" (fromNumber 0.0) ]))
    Transformer -> Nothing

-- | What `powerFlowImpl` answers: PowerModels' solution (`vm`, `va` per
-- | bus, `pg`, `qg` per generator, per unit and radians) and branch flows
-- | (`pf`, `qf`, `pt`, `qt`, per unit; `null` for a branch that is open,
-- | where PowerModels gives NaN).
type PowerFlowAnswer =
  { converged :: Boolean
  , bus :: Object { vm :: Number, va :: Number }
  , gen :: Object { pg :: Number, qg :: Number }
  , branch :: Object { pf :: Maybe Number, qf :: Maybe Number, pt :: Maybe Number, qt :: Maybe Number }
  }

answerCodec :: CA.JsonCodec PowerFlowAnswer
answerCodec = CAR.object "PowerFlowAnswer"
  { converged: CA.boolean
  , bus: CAC.foreignObject (CAR.object "busSolution" { vm: CA.number, va: CA.number })
  , gen: CAC.foreignObject (CAR.object "genSolution" { pg: CA.number, qg: CA.number })
  , branch: CAC.foreignObject
      (CAR.object "branchFlow" { pf: CAC.maybe CA.number, qf: CAC.maybe CA.number, pt: CAC.maybe CA.number, qt: CAC.maybe CA.number })
  }

-- | PowerModels' answer, read as pandapower reports a solve (the rules
-- | were read off pandapower 3.5.6's results and its `results_branch.py`):
-- |
-- | - a bus with no path to the slack has no result;
-- | - a line with a dead end has none; an open line between live buses
-- |   reports zeros; a closed one reports its from-end flow, its losses
-- |   (`pf + pt`) and its loading: the larger of its two end currents,
-- |   `sqrt (p² + q²) / (vm × kV) / √3` in kA, over `max_i_ka`, in percent;
-- | - a load reports its set-point if it is in service at a live bus, and
-- |   0 otherwise; a generator at a dead bus reports 0.
solveResultFrom :: PowerModelsCase -> CaseData -> Set.Set Int -> SolveSpec -> PowerFlowAnswer -> SolveResult
solveResultFrom pm caseData live spec answer
  | not answer.converged =
      { converged: false, buses: [], lines: [], transformers: [], loads: [], generators: [], externalGrids: [] }
  | otherwise =
      { converged: true
      , buses: map busResult pm.buses
      , lines: map lineResult caseData.lines
      , transformers: []
      , loads: map loadResult spec.loads
      , generators: map (genResult generatorTable) caseData.generators
      , externalGrids: map (genResult externalGridTable) caseData.externalGrids
      }
  where
  base = pm.baseMva
  isLive id = Set.member id live
  busSolution id = if isLive id then Object.lookup (show id) answer.bus else Nothing
  busResult b = (\s -> { voltagePu: s.vm, angleDegrees: s.va * 180.0 / pi }) <$> busSolution b.id
  kvOf id = maybe 0.0 _.baseKv (find (\b -> b.id == id) pm.buses)
  branchOf line = find (\b -> b.line == line.index) pm.branches
  lineResult line = do
    branch <- branchOf line
    from <- busSolution branch.fromBus
    to <- busSolution branch.toBus
    let open = not branch.inService || elem { kind: Line, index: line.index } spec.branchesOut
    if open then pure { loadingPercent: 0.0, pFromMw: 0.0, qFromMvar: 0.0, lossMw: 0.0 }
    else do
      flow <- Object.lookup (show branch.id) answer.branch
      pf <- map (_ * base) flow.pf
      qf <- map (_ * base) flow.qf
      pt <- map (_ * base) flow.pt
      qt <- map (_ * base) flow.qt
      let
        current p q vm kv = sqrt (p * p + q * q) / (vm * kv) / sqrt 3.0
        iFrom = current pf qf from.vm (kvOf branch.fromBus)
        iTo = current pt qt to.vm (kvOf branch.toBus)
      pure { loadingPercent: max iFrom iTo / branch.maxCurrentKa * 100.0, pFromMw: pf, qFromMvar: qf, lossMw: pf + pt }
  loadResult l = Just
    if l.inService && isLive (unwrap l.bus + 1) then l.pMw else 0.0
  genResult :: forall r. Int -> { index :: Int, bus :: BusId | r } -> Maybe { pMw :: Number, qMvar :: Number }
  genResult table g = case find (\x -> x.table == table && x.index == g.index) pm.gens of
    Nothing -> Nothing
    Just gen
      | not (isLive gen.bus) || not gen.inService -> Just { pMw: 0.0, qMvar: 0.0 }
      | otherwise -> (\s -> { pMw: s.pg * base, qMvar: s.qg * base }) <$> Object.lookup (show gen.id) answer.gen

-- | When the power flow has converged: the largest power mismatch at any
-- | bus, in MVA. The figure pandapower's `runpp` is given by default
-- | (`tolerance_mva`), handed to PowerModels' Newton solver (NLsolve's
-- | `ftol`) per unit. PowerModels' own default is 100 times looser (1e-8
-- | per unit, 1e-6 MVA here), and with it the two columns differed by up
-- | to 8e-6 of a loading at load factor 3.0; with this, by 3e-6, and
-- | that much is pandapower's, which stops earlier: solved to 1e-13 MVA
-- | pandapower agrees with this column to about 1e-11
-- | (columns/julia/README.md, "How close").
tolerance :: Number
tolerance = 1.0e-8

narrow :: SolveResult -> Flows
narrow r =
  { converged: r.converged
  , busVoltagePu: map (map _.voltagePu) r.buses
  , lineLoadingPercent: map (map _.loadingPercent) r.lines
  , transformerLoadingPercent: map (map _.loadingPercent) r.transformers
  }

-- | The solver over the case files in a directory (`<case>.m`). Each file
-- | is read once, when it is first asked for.
makeSolver :: String -> Effect (Solver Effect)
makeSolver directory = do
  cases <- Ref.new Map.empty
  let
    caseFor name = do
      known <- Ref.read cases
      case Map.lookup (unwrap name) known of
        Just found -> pure found
        Nothing -> do
          pm <- readCase (directory <> "/" <> unwrap name <> ".m")
          let found = { pm, caseData: describeCase name pm }
          Ref.modify_ (Map.insert (unwrap name) found) cases
          pure found
    solve spec = do
      { pm, caseData } <- caseFor spec.caseName
      let live = energisedBuses pm spec
      json <- runEffectFn3 powerFlowImpl pm.file (powerFlowRequest pm live spec) (tolerance / pm.baseMva)
      case CA.decode answerCodec json of
        Left err -> throw ("PowerModels' answer does not decode: " <> CA.printJsonDecodeError err)
        Right answer -> pure (solveResultFrom pm caseData live spec answer)
    flows spec = narrow <$> solve spec
    -- N-1: PowerModels has no contingency analysis, so the loop is ours.
    -- The intact network, then each outage on top of the operating point.
    sweep s = do
      intact <- flows s.base
      outages <- for s.outages \outage -> do
        row <- flows (s.base { branchesOut = s.base.branchesOut <> [ outage ] })
        pure { outage, row }
      pure { intact, outages }
  pure
    { describe: \name -> _.caseData <$> caseFor name
    , solve
    , flows
    , sweep
    }
