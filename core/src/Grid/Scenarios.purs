-- | The demonstration case, and the set of questions the differential test
-- | asks of the analysis on both backends.
module Grid.Scenarios
  ( demoCase
  , demoLoadFactor
  , network
  , answers
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec)
import Data.Argonaut.Core (Json, fromArray, fromObject, fromString)
import Data.Either (Either(..))
import Data.Codec.Argonaut as CA
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Foreign.Object as Object
import Glassbox.Spec (ConfigId(..), Value(..))
import Grid.Api (SettingScope(..), contingencyReportCodec, networkMetricsCodec, overcurrentRelay, protectionReportCodec)
import Grid.Contingency (analyse)
import Grid.Dispatch (operatingPoint)
import Grid.Metrics (metrics)
import Grid.Network (networkState)
import Grid.Protection (Machines, ProtectionParameters, describeProblem, maximumCount, maximumDurationMs, protect)
import Grid.Severity (defaultLimits)
import Grid.Solver (CaseData, Solver, branchElements, branchIdOf)
import Grid.Types (BranchId(..), CaseName(..), LoadFactor(..), NetworkState, networkStateCodec)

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
answers :: forall m. MonadRec m => Machines -> Solver m -> m Json
answers machines solver = do
  caseData <- solver.describe demoCase
  networks <- traverse (network solver caseData) loadFactors
  metricsAt <- traverse (\lf -> metrics <$> network solver caseData lf) loadFactors
  contingencies <- traverse (analyse solver defaultLimits caseData) (loadFactors <> highLoadFactors)
  let
    seeds = map (\e -> [ branchIdOf e ]) (branchElements caseData)
    single lf forcedOut = { forcedOut, loadFactor: lf, underVoltage: true, settings: [] }
    runs = (protectionLoadFactors >>= \lf -> map (single lf) seeds) <> protectionVariations
  protections <- traverse (protect solver machines caseData) runs
  pure $ fromObject $ Object.fromFoldable
    [ Tuple "network" (fromArray (map (CA.encode networkStateCodec) networks))
    , Tuple "metrics" (fromArray (map (CA.encode networkMetricsCodec) metricsAt))
    , Tuple "contingency" (fromArray (map (CA.encode contingencyReportCodec) contingencies))
    , Tuple "protection" (fromArray (map protectionJson protections))
    ]
  where
  loadFactors = map LoadFactor [ 0.5, 0.7, 0.9, 1.0, 1.2 ]
  -- Up to the API's maximum (`Grid.Request.loadFactorRange`): where
  -- pandapower's own summary named an outage as its own worst case.
  highLoadFactors = map LoadFactor [ 0.1, 1.5, 2.0, 3.0 ]
  protectionLoadFactors = map LoadFactor [ 0.7, 0.9, 1.0 ]
  protectionJson = case _ of
    Left problems -> fromString ("refused: " <> show (map describeProblem problems))
    Right report -> CA.encode protectionReportCodec report

-- | Protection runs beyond one branch out at the default settings: no
-- | under-voltage relays, no reclose, a longer trip delay, the intact network,
-- | two branches at once, and every relay at the bounds a request may set
-- | (`Grid.Protection.maximumDurationMs`, `maximumCount`), where a due time
-- | would have wrapped on JavaScript and not on Python before the bounds.
protectionVariations :: Array ProtectionParameters
protectionVariations =
  [ { forcedOut: [ BranchId 9 ], loadFactor: LoadFactor 0.7, underVoltage: false, settings: [] }
  , { forcedOut: [ BranchId 9 ], loadFactor: LoadFactor 0.9, underVoltage: true, settings: [ everyRelay "reclose-attempts" (VNumber 0.0) ] }
  , { forcedOut: [ BranchId 9 ], loadFactor: LoadFactor 0.9, underVoltage: true, settings: [ everyRelay "trip-delay-ms" (VNumber 4000.0) ] }
  , { forcedOut: [], loadFactor: LoadFactor 1.0, underVoltage: true, settings: [] }
  , { forcedOut: [ BranchId 9, BranchId 35 ], loadFactor: LoadFactor 0.8, underVoltage: true, settings: [] }
  , { forcedOut: [ BranchId 27 ], loadFactor: LoadFactor 1.0, underVoltage: false, settings: atTheBounds }
  , { forcedOut: [ BranchId 27 ], loadFactor: LoadFactor 1.0, underVoltage: false, settings: [ everyRelay "reclose-attempts" (VNumber maximumCount), everyRelay "trip-delay-ms" (VNumber 0.0), everyRelay "dead-time-ms" (VNumber 0.0) ] }
  ]
  where
  everyRelay config value = { scope: EveryDeviceOf overcurrentRelay, config: ConfigId config, value }
  atTheBounds =
    [ everyRelay "trip-delay-ms" (VNumber maximumDurationMs)
    , everyRelay "dead-time-ms" (VNumber maximumDurationMs)
    , everyRelay "reclaim-ms" (VNumber maximumDurationMs)
    , everyRelay "reclose-attempts" (VNumber maximumCount)
    ]
