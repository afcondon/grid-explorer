-- | The demonstration case, and the set of questions the differential test
-- | asks of the analysis on both backends.
module Grid.Scenarios
  ( demoCase
  , demoLoadFactor
  , network
  , answers
  ) where

import Prelude

import Data.Argonaut.Core (Json, fromArray, fromObject)
import Data.Codec.Argonaut as CA
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Foreign.Object as Object
import Grid.Api (cascadeReportCodec, contingencyReportCodec, networkMetricsCodec)
import Grid.Cascade (defaultConfig, simulate)
import Grid.Contingency (analyse)
import Grid.Dispatch (operatingPoint)
import Grid.Metrics (metrics)
import Grid.Network (networkState)
import Grid.Severity (defaultLimits)
import Grid.Solver (CaseData, Solver, branchElements, branchIdOf)
import Grid.Types (CaseName(..), LoadFactor(..), NetworkState, networkStateCodec)

-- | pandapower's `case30`: the MATPOWER case, a modified IEEE 30-bus system.
-- | Unlike case14 it has real per-line thermal ratings, six distinct values
-- | rather than one placeholder. Without them no contingency can ever exceed
-- | a limit and the whole analysis reads green.
demoCase :: CaseName
demoCase = CaseName "case30"

-- | The operating point a request gets when it names none.
demoLoadFactor :: LoadFactor
demoLoadFactor = LoadFactor 0.7

-- | The intact network at a load factor.
network :: forall m. Monad m => Solver m -> CaseData -> LoadFactor -> m NetworkState
network solver caseData loadFactor = do
  let spec = operatingPoint caseData loadFactor
  result <- solver.solve spec
  pure (networkState caseData loadFactor spec result)

-- | Every answer the API gives, at several operating points, as JSON. The
-- | Python column computes it against pandapower and records the solver's
-- | side; the JavaScript test computes it again from the record. The two
-- | texts must be identical.
answers :: forall m. Monad m => Solver m -> m Json
answers solver = do
  caseData <- solver.describe demoCase
  networks <- traverse (network solver caseData) loadFactors
  metricsAt <- traverse (\lf -> metrics <$> network solver caseData lf) loadFactors
  contingencies <- traverse (analyse solver defaultLimits caseData) loadFactors
  let seeds = map (\e -> [ branchIdOf e ]) (branchElements caseData)
  cascades <- traverse
    (\lf -> traverse (simulate solver defaultConfig caseData lf) seeds)
    cascadeLoadFactors
  pure $ fromObject $ Object.fromFoldable
    [ Tuple "network" (fromArray (map (CA.encode networkStateCodec) networks))
    , Tuple "metrics" (fromArray (map (CA.encode networkMetricsCodec) metricsAt))
    , Tuple "contingency" (fromArray (map (CA.encode contingencyReportCodec) contingencies))
    , Tuple "cascade" (fromArray (map (fromArray <<< map (CA.encode cascadeReportCodec)) cascades))
    ]
  where
  loadFactors = map LoadFactor [ 0.5, 0.7, 0.9, 1.0, 1.2 ]
  cascadeLoadFactors = map LoadFactor [ 0.7, 1.0 ]
