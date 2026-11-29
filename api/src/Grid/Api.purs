-- | The HTTP contract of the Grid Explorer: where each question is asked, the
-- | type of each answer, and the one codec for each.
-- |
-- | Both columns compile this module. The Python column encodes every answer
-- | with the codec here and prints it with `Data.Argonaut.Core.stringify`; the
-- | page parses the text and decodes it with the same codec. There is no
-- | second writer of the shape anywhere: the Flask binding is handed text.
module Grid.Api
  ( Envelope
  , ok
  , envelopeCodec
  , Failure
  , failure
  , failureCodec
  , networkPath
  , contingencyPath
  , metricsPath
  , simulatePath
  , loadFactorParam
  , SimulateRequest
  , simulateRequestCodec
  , Limits
  , limitsCodec
  , Overload
  , overloadCodec
  , UnderVoltage
  , underVoltageCodec
  , IntactCase
  , intactCaseCodec
  , OutageVerdict
  , outageVerdictCodec
  , BranchExposure
  , branchExposureCodec
  , ContingencyReport
  , contingencyReportCodec
  , CascadeStep
  , cascadeStepCodec
  , CascadeReport
  , cascadeReportCodec
  , TopologyMetrics
  , topologyMetricsCodec
  , LoadingMetrics
  , loadingMetricsCodec
  , NetworkMetrics
  , networkMetricsCodec
  ) where

import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Maybe (Maybe)
import Grid.Types (BranchId, BranchKind, BusId, CaseName, LoadFactor, NetworkState, Severity, branchIdCodec, branchKindCodec, busIdCodec, caseNameCodec, loadFactorCodec, networkStateCodec, severityCodec)

-- | Every answer is wrapped the same way.
type Envelope a =
  { success :: Boolean
  , data :: a
  , error :: String
  }

ok :: forall a. a -> Envelope a
ok a = { success: true, data: a, error: "" }

envelopeCodec :: forall a. String -> CA.JsonCodec a -> CA.JsonCodec (Envelope a)
envelopeCodec name dataCodec = CAR.object name
  { success: CA.boolean
  , data: dataCodec
  , error: CA.string
  }

-- | A refusal or a fault. It has no `data`: read `success` first. Every
-- | answer, good or bad, decodes at this type.
type Failure =
  { success :: Boolean
  , error :: String
  }

failure :: String -> Failure
failure why = { success: false, error: why }

failureCodec :: CA.JsonCodec Failure
failureCodec = CAR.object "Failure" { success: CA.boolean, error: CA.string }

networkPath :: String
networkPath = "/api/network"

contingencyPath :: String
contingencyPath = "/api/contingency"

metricsPath :: String
metricsPath = "/api/metrics"

simulatePath :: String
simulatePath = "/api/simulate"

-- | The query parameter (and request-body field) carrying the load factor.
loadFactorParam :: String
loadFactorParam = "loadFactor"

-- | Body of `POST /api/simulate`. With no `loadFactor` the API's default is
-- | used.
type SimulateRequest =
  { initialFailures :: Array BranchId
  , loadFactor :: Maybe LoadFactor
  }

simulateRequestCodec :: CA.JsonCodec SimulateRequest
simulateRequestCodec = CAR.object "SimulateRequest"
  { initialFailures: CA.array branchIdCodec
  , loadFactor: CAR.optional loadFactorCodec
  }

-- | The thresholds a planner would argue about, in one record, and sent with
-- | every N-1 answer so the answer says what it was judged against.
-- |
-- | Loadings are percentages of thermal rating; voltages are per unit.
-- | A violation that already exists in the intact network is not blamed on
-- | an outage unless the outage makes it worse by more than the margin.
type Limits =
  { criticalLoadingPercent :: Number
  , warningLoadingPercent :: Number
  , criticalVoltagePu :: Number
  , warningVoltagePu :: Number
  , worseningMarginPercent :: Number
  , worseningMarginPu :: Number
  }

limitsCodec :: CA.JsonCodec Limits
limitsCodec = CAR.object "Limits"
  { criticalLoadingPercent: CA.number
  , warningLoadingPercent: CA.number
  , criticalVoltagePu: CA.number
  , warningVoltagePu: CA.number
  , worseningMarginPercent: CA.number
  , worseningMarginPu: CA.number
  }

-- | A branch over a loading limit. In an outage's verdict, `intactLoadingPercent`
-- | is the same branch with nothing out, so a reader can see why it was
-- | blamed. `level` is the limit it crossed: `Warning` or `Critical`.
type Overload =
  { branch :: BranchId
  , level :: Severity
  , loadingPercent :: Number
  , intactLoadingPercent :: Maybe Number
  }

overloadCodec :: CA.JsonCodec Overload
overloadCodec = CAR.object "Overload"
  { branch: branchIdCodec
  , level: severityCodec
  , loadingPercent: CA.number
  , intactLoadingPercent: CAR.optional CA.number
  }

-- | A bus under a voltage limit. Only the lower edge is checked.
type UnderVoltage =
  { bus :: BusId
  , level :: Severity
  , voltagePu :: Number
  , intactVoltagePu :: Maybe Number
  }

underVoltageCodec :: CA.JsonCodec UnderVoltage
underVoltageCodec = CAR.object "UnderVoltage"
  { bus: busIdCodec
  , level: severityCodec
  , voltagePu: CA.number
  , intactVoltagePu: CAR.optional CA.number
  }

-- | The network with nothing out. Its violations are its own, and are
-- | reported here rather than charged to every outage.
type IntactCase =
  { converged :: Boolean
  , overloads :: Array Overload
  , underVoltages :: Array UnderVoltage
  , maxLoadingPercent :: Maybe Number
  , minVoltagePu :: Maybe Number
  }

intactCaseCodec :: CA.JsonCodec IntactCase
intactCaseCodec = CAR.object "IntactCase"
  { converged: CA.boolean
  , overloads: CA.array overloadCodec
  , underVoltages: CA.array underVoltageCodec
  , maxLoadingPercent: CAR.optional CA.number
  , minVoltagePu: CAR.optional CA.number
  }

-- | One outage and the planner's verdict on it.
-- |
-- | `overloads` and `underVoltages` are only those charged to this outage:
-- | new, or made worse by more than the margin. `islandedBuses` are buses
-- | that had a voltage with nothing out and have none with this branch out;
-- | `loadLostMw` and `generationLostMw` are the set-points at them.
-- | The `max`/`min` fields describe the surviving network whatever the
-- | verdict, and are absent when the power flow did not solve.
type OutageVerdict =
  { outage :: BranchId
  , kind :: BranchKind
  , converged :: Boolean
  , severity :: Severity
  , overloads :: Array Overload
  , underVoltages :: Array UnderVoltage
  , islandedBuses :: Array BusId
  , loadLostMw :: Number
  , generationLostMw :: Number
  , maxLoadingPercent :: Maybe Number
  , worstLoadedBranch :: Maybe BranchId
  , minVoltagePu :: Maybe Number
  , worstVoltageBus :: Maybe BusId
  }

outageVerdictCodec :: CA.JsonCodec OutageVerdict
outageVerdictCodec = CAR.object "OutageVerdict"
  { outage: branchIdCodec
  , kind: branchKindCodec
  , converged: CA.boolean
  , severity: severityCodec
  , overloads: CA.array overloadCodec
  , underVoltages: CA.array underVoltageCodec
  , islandedBuses: CA.array busIdCodec
  , loadLostMw: CA.number
  , generationLostMw: CA.number
  , maxLoadingPercent: CAR.optional CA.number
  , worstLoadedBranch: CAR.optional branchIdCodec
  , minVoltagePu: CAR.optional CA.number
  , worstVoltageBus: CAR.optional busIdCodec
  }

-- | One branch seen from the whole sweep: what it carries intact, the most it
-- | carries under any single outage and which outage that is (both from
-- | pandapower's `run_contingency`), and the verdict on taking it out.
-- | What the page colours a line by.
type BranchExposure =
  { branch :: BranchId
  , intactLoadingPercent :: Maybe Number
  , worstLoadingPercent :: Maybe Number
  , worstOutage :: Maybe BranchId
  , outageSeverity :: Maybe Severity
  }

branchExposureCodec :: CA.JsonCodec BranchExposure
branchExposureCodec = CAR.object "BranchExposure"
  { branch: branchIdCodec
  , intactLoadingPercent: CAR.optional CA.number
  , worstLoadingPercent: CAR.optional CA.number
  , worstOutage: CAR.optional branchIdCodec
  , outageSeverity: CAR.optional severityCodec
  }

-- | N-1: every in-service branch out in turn, worst first.
type ContingencyReport =
  { caseName :: CaseName
  , loadFactor :: LoadFactor
  , limits :: Limits
  , intact :: IntactCase
  , totalOutages :: Int
  , criticalCount :: Int
  , warningCount :: Int
  , safeCount :: Int
  , outages :: Array OutageVerdict
  , branches :: Array BranchExposure
  }

contingencyReportCodec :: CA.JsonCodec ContingencyReport
contingencyReportCodec = CAR.object "ContingencyReport"
  { caseName: caseNameCodec
  , loadFactor: loadFactorCodec
  , limits: limitsCodec
  , intact: intactCaseCodec
  , totalOutages: CA.int
  , criticalCount: CA.int
  , warningCount: CA.int
  , safeCount: CA.int
  , outages: CA.array outageVerdictCodec
  , branches: CA.array branchExposureCodec
  }

-- | One round of a cascade: what was over its rating, what tripped, which
-- | buses lost their last path to a source, and the load that went with them.
type CascadeStep =
  { round :: Int
  , overloadedLines :: Array BranchId
  , trippedLines :: Array BranchId
  , islandedBuses :: Array BusId
  , loadShedMw :: Number
  , cumulativeLoadLostMw :: Number
  }

cascadeStepCodec :: CA.JsonCodec CascadeStep
cascadeStepCodec = CAR.object "CascadeStep"
  { round: CA.int
  , overloadedLines: CA.array branchIdCodec
  , trippedLines: CA.array branchIdCodec
  , islandedBuses: CA.array busIdCodec
  , loadShedMw: CA.number
  , cumulativeLoadLostMw: CA.number
  }

type CascadeReport =
  { caseName :: CaseName
  , loadFactor :: LoadFactor
  , converged :: Boolean
  , initialFailures :: Array BranchId
  , steps :: Array CascadeStep
  , totalLoadLostMw :: Number
  , totalLinesLost :: Int
  , cascadeDepth :: Int
  , finalNetwork :: NetworkState
  }

cascadeReportCodec :: CA.JsonCodec CascadeReport
cascadeReportCodec = CAR.object "CascadeReport"
  { caseName: caseNameCodec
  , loadFactor: loadFactorCodec
  , converged: CA.boolean
  , initialFailures: CA.array branchIdCodec
  , steps: CA.array cascadeStepCodec
  , totalLoadLostMw: CA.number
  , totalLinesLost: CA.int
  , cascadeDepth: CA.int
  , finalNetwork: networkStateCodec
  }

type TopologyMetrics =
  { busCount :: Int
  , branchCount :: Int
  , generatorCount :: Int
  , averageDegree :: Number
  , maxDegree :: Int
  , diameter :: Int
  , componentCount :: Int
  , isConnected :: Boolean
  }

topologyMetricsCodec :: CA.JsonCodec TopologyMetrics
topologyMetricsCodec = CAR.object "TopologyMetrics"
  { busCount: CA.int
  , branchCount: CA.int
  , generatorCount: CA.int
  , averageDegree: CA.number
  , maxDegree: CA.int
  , diameter: CA.int
  , componentCount: CA.int
  , isConnected: CA.boolean
  }

type LoadingMetrics =
  { maxLoadingPercent :: Number
  , meanLoadingPercent :: Number
  , medianLoadingPercent :: Number
  , overloadedCount :: Int
  , totalLoadMw :: Number
  , totalGenMw :: Number
  , totalLossMw :: Number
  , lossPercent :: Number
  }

loadingMetricsCodec :: CA.JsonCodec LoadingMetrics
loadingMetricsCodec = CAR.object "LoadingMetrics"
  { maxLoadingPercent: CA.number
  , meanLoadingPercent: CA.number
  , medianLoadingPercent: CA.number
  , overloadedCount: CA.int
  , totalLoadMw: CA.number
  , totalGenMw: CA.number
  , totalLossMw: CA.number
  , lossPercent: CA.number
  }

type NetworkMetrics =
  { caseName :: CaseName
  , topology :: TopologyMetrics
  , loading :: LoadingMetrics
  }

networkMetricsCodec :: CA.JsonCodec NetworkMetrics
networkMetricsCodec = CAR.object "NetworkMetrics"
  { caseName: caseNameCodec
  , topology: topologyMetricsCodec
  , loading: loadingMetricsCodec
  }
