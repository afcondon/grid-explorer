-- | N-1 contingency analysis: take out one branch at a time and judge what
-- | the network does.
-- |
-- | The loop is the solver's. The sweep is described once (`SweepSpec`: an
-- | operating point and the branches to take out) and handed to the solver,
-- | which hands back, in one crossing, what each outage left: on Python by
-- | `pandapower.contingency.run_contingency`, on Julia by a loop over
-- | PowerModels' power flow (`Grid.PowerModels`), PowerModels having no
-- | contingency analysis. What is judged, and how,
-- | is here: the limits, what is charged to an outage and what was already
-- | there, what an islanded bus costs, the order the outages are read in,
-- | and each branch's worst case and the outage that causes it.
-- |
-- | The worst case is a fold over the rows, not `run_contingency`'s own
-- | summary. That summary names a branch's own outage as its worst case
-- | when the outage that gives the maximum is the one folded in second
-- | (pandapower 3.5.6; `upstream/pandapower-run-contingency-cause.md`).
module Grid.Contingency
  ( analyse
  , report
  , candidateOutages
  , loadingResolution
  , voltageResolution
  , atResolution
  ) where

import Prelude

import Data.Array (catMaybes, elem, filter, find, length, mapWithIndex, sortBy)
import Data.Foldable (foldl, sum)
import Data.Maybe (Maybe(..), isJust, isNothing, maybe)
import Data.Newtype (unwrap)
import Data.Number (floor)
import Data.Tuple (Tuple(..))
import Grid.Api (BranchExposure, ContingencyReport, IntactCase, Limits, Overload, OutageVerdict, UnderVoltage)
import Grid.Dispatch (operatingPoint)
import Grid.Network (loadAtBuses, resultAt)
import Grid.Severity (chargedLoadingLevel, chargedVoltageLevel, loadingLevel, outageSeverity, voltageLevel)
import Grid.Solver (BranchElement, CaseData, Flows, Solver, SolveSpec, SweepResult, branchIdOf)
import Grid.Types (BranchKind(..), BusId, LoadFactor, Severity(..), severityRank)

-- | Branches worth opening: those in service in the case. An already-open
-- | branch has no outage to simulate.
candidateOutages :: CaseData -> Array BranchElement
candidateOutages caseData =
  map (\l -> { kind: Line, index: l.index }) (filter _.inService caseData.lines)
    <> map (\t -> { kind: Transformer, index: t.index }) (filter _.inService caseData.transformers)

-- | N-1 at a load factor: one sweep, then the verdicts.
analyse :: forall m. Monad m => Solver m -> Limits -> CaseData -> LoadFactor -> m ContingencyReport
analyse solver limits caseData loadFactor = do
  let base = operatingPoint caseData loadFactor
  swept <- solver.sweep { base, outages: candidateOutages caseData }
  pure (report limits caseData loadFactor base swept)

-- | Where each branch sits in its table, and so in every result array.
type Slot = { element :: BranchElement, position :: Int, inService :: Boolean }

slots :: CaseData -> Array Slot
slots caseData =
  mapWithIndex (\i l -> { element: { kind: Line, index: l.index }, position: i, inService: l.inService }) caseData.lines
    <> mapWithIndex (\i t -> { element: { kind: Transformer, index: t.index }, position: i, inService: t.inService }) caseData.transformers

-- | A branch's loading in a row, if it carries a defined flow there: in
-- | service in the case, not the branch taken out, and with a result.
loadingIn :: Flows -> Maybe BranchElement -> Slot -> Maybe Number
loadingIn row outage slot
  | not slot.inService = Nothing
  | outage == Just slot.element = Nothing
  | otherwise = case slot.element.kind of
      Line -> resultAt row.lineLoadingPercent slot.position
      Transformer -> resultAt row.transformerLoadingPercent slot.position

report :: Limits -> CaseData -> LoadFactor -> SolveSpec -> SweepResult -> ContingencyReport
report limits caseData loadFactor base swept =
  { caseName: caseData.name
  , loadFactor
  , limits
  , intact: intactCase
  , totalOutages: length verdicts
  , criticalCount: count Critical
  , warningCount: count Warning
  , safeCount: count Safe
  , outages: ordered
  , branches: map exposure branchSlots
  }
  where
  branchSlots = slots caseData
  busIds = map _.index caseData.buses

  intactLoading slot = loadingIn swept.intact Nothing slot
  intactVoltage i = resultAt swept.intact.busVoltagePu i

  intactCase :: IntactCase
  intactCase =
    { converged: swept.intact.converged
    , overloads: catMaybes (map intactOverload branchSlots)
    , underVoltages: catMaybes (mapWithIndex intactUnderVoltage busIds)
    , maxLoadingPercent: _.value <$> heaviest loadingResolution (map (\s -> Tuple s (intactLoading s)) branchSlots)
    , minVoltagePu: _.value <$> lowest voltageResolution (mapWithIndex (\i b -> Tuple b (intactVoltage i)) busIds)
    }

  intactOverload slot = do
    loading <- intactLoading slot
    level <- loadingLevel limits loading
    pure { branch: branchIdOf slot.element, level, loadingPercent: loading, intactLoadingPercent: Nothing }

  intactUnderVoltage i bus = do
    voltage <- intactVoltage i
    level <- voltageLevel limits voltage
    pure { bus, level, voltagePu: voltage, intactVoltagePu: Nothing }

  verdicts = map (\swept' -> verdict swept'.outage swept'.row) swept.outages

  verdict :: BranchElement -> Flows -> OutageVerdict
  verdict outage row
    | not row.converged =
        { outage: branchIdOf outage
        , kind: outage.kind
        , converged: false
        , severity: outageSeverity
            { converged: false, overloads: [], underVoltages: [], loadLostMw: 0.0, generationLostMw: 0.0 }
        , overloads: []
        , underVoltages: []
        , islandedBuses: []
        , loadLostMw: 0.0
        , generationLostMw: 0.0
        , maxLoadingPercent: Nothing
        , worstLoadedBranch: Nothing
        , minVoltagePu: Nothing
        , worstVoltageBus: Nothing
        }
    | otherwise =
        let
          loadings = map (\s -> Tuple s (loadingIn row (Just outage) s)) branchSlots
          voltages = mapWithIndex (\i b -> Tuple b (resultAt row.busVoltagePu i)) busIds
          islanded = catMaybes
            ( mapWithIndex
                ( \i b ->
                    if isJust (intactVoltage i) && isNothing (resultAt row.busVoltagePu i) then Just b
                    else Nothing
                )
                busIds
            )
          overloads = catMaybes (map chargedOverload loadings)
          underVoltages = catMaybes (mapWithIndex chargedUnderVoltage voltages)
          loadLostMw = loadAtBuses base islanded
          generationLostMw = generationAt islanded
          worstLoading = heaviest loadingResolution loadings
          worstVoltage = lowest voltageResolution voltages
        in
          { outage: branchIdOf outage
          , kind: outage.kind
          , converged: true
          , severity: outageSeverity { converged: true, overloads, underVoltages, loadLostMw, generationLostMw }
          , overloads
          , underVoltages
          , islandedBuses: islanded
          , loadLostMw
          , generationLostMw
          , maxLoadingPercent: _.value <$> worstLoading
          , worstLoadedBranch: (branchIdOf <<< _.key.element) <$> worstLoading
          , minVoltagePu: _.value <$> worstVoltage
          , worstVoltageBus: _.key <$> worstVoltage
          }

  chargedOverload :: Tuple Slot (Maybe Number) -> Maybe Overload
  chargedOverload (Tuple slot loading') = do
    loading <- loading'
    let before = intactLoading slot
    level <- chargedLoadingLevel limits before loading
    pure { branch: branchIdOf slot.element, level, loadingPercent: loading, intactLoadingPercent: before }

  chargedUnderVoltage :: Int -> Tuple BusId (Maybe Number) -> Maybe UnderVoltage
  chargedUnderVoltage i (Tuple bus voltage') = do
    voltage <- voltage'
    let before = intactVoltage i
    level <- chargedVoltageLevel limits before voltage
    pure { bus, level, voltagePu: voltage, intactVoltagePu: before }

  -- The set-points of the generators standing at these buses. The slack is
  -- never among them: its island is, by definition, the live one.
  generationAt buses =
    sum (map _.pMw (filter (\g -> maybe false (\d -> elem d.bus buses) (generatorData g.index)) base.generators))
  generatorData i = find (\g -> g.index == i) caseData.generators

  ordered = sortBy readingOrder verdicts

  count which = length (filter (\v -> v.severity == which) verdicts)

  -- A branch's highest loading over every outage that solved, and the
  -- outage that gives it, the first in sweep order (by branch) on a tie at
  -- `loadingResolution`. Its own
  -- outage is never a candidate: `loadingIn` gives a branch no loading in
  -- the row where it is the one out.
  exposure :: Slot -> BranchExposure
  exposure slot =
    let
      worst = heaviest loadingResolution (map (\o -> Tuple o.outage (loadingIn o.row (Just o.outage) slot)) swept.outages)
    in
      { branch: branchIdOf slot.element
      , intactLoadingPercent: intactLoading slot
      , worstLoadingPercent: _.value <$> worst
      , worstOutage: (branchIdOf <<< _.key) <$> worst
      , outageSeverity: _.severity <$> find (\v -> v.outage == branchIdOf slot.element) verdicts
      }

-- | Worst first; then the most load lost; then the heaviest loading, at
-- | `loadingResolution`; then by branch, so the order is total and the same
-- | on every backend and under every solver.
readingOrder :: OutageVerdict -> OutageVerdict -> Ordering
readingOrder a b =
  comparing (severityRank <<< _.severity) a b
    <> comparing (negate <<< _.loadLostMw) a b
    <> comparing (negate <<< maybe (-1.0) (atResolution loadingResolution) <<< _.maxLoadingPercent) a b
    <> comparing (unwrap <<< _.outage) a b

-- | How finely a score is ranked. Two scores closer than this are the same
-- | score, and the tie goes to the first by branch or bus.
-- |
-- | Without it, an order depends on the solver's last digits. Outages 10
-- | and 13 of case30 leave the network loaded the same: pandapower's two
-- | maxima differ by about 1e-12 %, and which comes first changed from one
-- | load factor to the next, as it did between pandapower and PowerModels.
-- | A branch's worst outage had the same fault where two outages give it
-- | the same loading. The resolution is a millionth of the unit: of a
-- | branch's rating (1e-4 percentage points) and of a per-unit voltage.
-- | pandapower and PowerModels differ by at most 1.2e-5 percentage points
-- | on a loading (columns/julia/README.md, "How close"), so a tie falls on
-- | both sides of a step of the grid only rarely, and the Julia column's
-- | check would show it. Two loadings that genuinely differ can fall in
-- | one step too: the closest such pair in the recorded sweeps is 8.7e-5
-- | apart (outages 26 and 2 at load factor 0.1), on the same side.
loadingResolution :: Number
loadingResolution = 1.0e4

voltageResolution :: Number
voltageResolution = 1.0e6

-- | A score on the grid of a resolution: whole steps of 1 / `perUnit`.
-- | `floor (x * perUnit + 0.5)` and not `round`, whose ties differ by
-- | runtime; multiplication by a power of ten and `floor` are the same IEEE
-- | operations everywhere.
atResolution :: Number -> Number -> Number
atResolution perUnit x = floor (x * perUnit + 0.5)

-- | The largest value at a resolution, with what it belongs to; the first
-- | on a tie.
heaviest :: forall k. Number -> Array (Tuple k (Maybe Number)) -> Maybe { key :: k, value :: Number }
heaviest perUnit = foldl step Nothing
  where
  step acc (Tuple key value') = case value' of
    Nothing -> acc
    Just value -> case acc of
      Just best | atResolution perUnit best.value >= atResolution perUnit value -> acc
      _ -> Just { key, value }

-- | The smallest value at a resolution, with what it belongs to; the first
-- | on a tie.
lowest :: forall k. Number -> Array (Tuple k (Maybe Number)) -> Maybe { key :: k, value :: Number }
lowest perUnit = foldl step Nothing
  where
  step acc (Tuple key value') = case value' of
    Nothing -> acc
    Just value -> case acc of
      Just best | atResolution perUnit best.value <= atResolution perUnit value -> acc
      _ -> Just { key, value }
