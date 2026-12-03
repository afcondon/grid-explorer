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
  , protectionPath
  , backendPath
  , Backend
  , backendCodec
  , loadFactorParam
  , MachineId(..)
  , machineIdCodec
  , machineIdOf
  , overcurrentRelay
  , underVoltageShedding
  , SettingScope(..)
  , Setting
  , settingCodec
  , ProtectionRequest
  , protectionRequestCodec
  , DeviceLayout
  , deviceLayoutCodec
  , ProtectionReport
  , protectionReportCodec
  , module Grid.Devices.Codec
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
  , TopologyMetrics
  , topologyMetricsCodec
  , LoadingMetrics
  , loadingMetricsCodec
  , NetworkMetrics
  , networkMetricsCodec
  ) where

import Prelude

import Data.Argonaut.Core as J
import Data.Codec as Codec
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), note)
import Data.Maybe (Maybe(..))
import Data.Newtype (class Newtype, unwrap)
import Data.Tuple (Tuple(..))
import Foreign.Object as Object
import Glassbox.Codec.JSON (specCodec)
import Glassbox.Spec (ConfigId(..), Spec, Value(..))
import Grid.Devices.Codec (attachmentCodec, deviceIdCodec, timelineCodec)
import Grid.Devices.Types (Attachment, DeviceId, Timeline)
import Grid.Types (BranchId, BranchKind, BusId, CaseName, LoadFactor, Severity, branchIdCodec, branchKindCodec, busIdCodec, caseNameCodec, loadFactorCodec, severityCodec)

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

protectionPath :: String
protectionPath = "/api/protection"

-- | Which backend is answering. Its own route, so that no other answer
-- | changes with the backend: the two APIs are held to the same answers
-- | everywhere else (`check/julia_api.py`), and this one is held to differ,
-- | field by field, by name.
backendPath :: String
backendPath = "/api/backend"

-- | The backend, in the words a visitor reads: the language the analysis
-- | was compiled to, the compiler, and the library that solves the power
-- | flows. Names, not a closed type: the page says them and never branches
-- | on them, so a third backend changes no page.
type Backend =
  { language :: String
  , compiler :: String
  , solver :: String
  }

backendCodec :: CA.JsonCodec Backend
backendCodec = CAR.object "Backend"
  { language: CA.string
  , compiler: CA.string
  , solver: CA.string
  }

-- | The query parameter (and request-body field) carrying the load factor.
loadFactorParam :: String
loadFactorParam = "loadFactor"

-- | A machine, by its artifact's `id`. The exhibit runs two; the API reads
-- | each from `<id>.json` in its machines directory.
newtype MachineId = MachineId String

derive instance newtypeMachineId :: Newtype MachineId _
derive newtype instance eqMachineId :: Eq MachineId
derive newtype instance ordMachineId :: Ord MachineId
derive newtype instance showMachineId :: Show MachineId

machineIdCodec :: CA.JsonCodec MachineId
machineIdCodec = CA.prismaticCodec "MachineId" (Just <<< MachineId) unwrap CA.string

machineIdOf :: Spec -> MachineId
machineIdOf spec = MachineId spec.id

-- | The definite-time overcurrent relay with auto-reclose, one per branch.
overcurrentRelay :: MachineId
overcurrentRelay = MachineId "overcurrent-relay"

-- | The under-voltage load-shedding relay, one per bus with load.
underVoltageShedding :: MachineId
underVoltageShedding = MachineId "under-voltage-shedding"

-- | Which devices a setting is for: every device running a machine, or one
-- | device.
data SettingScope
  = EveryDeviceOf MachineId
  | OneDevice DeviceId

derive instance eqSettingScope :: Eq SettingScope

-- | One config value overridden for a run. `config` is a config the
-- | machine declares and `value` must be of the kind of its default
-- | (`Grid.Request` checks both before anything runs).
type Setting =
  { scope :: SettingScope
  , config :: ConfigId
  , value :: Value
  }

-- | `{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 0}`,
-- | or `{"device": "oc-39", ...}` for one device. Exactly one of the two.
-- | A value is its bare JSON self, as in a Glassbox artifact.
settingCodec :: CA.JsonCodec Setting
settingCodec = Codec.codec' decode encode
  where
  encode setting = J.fromObject (Object.fromFoldable (scopePart <> rest))
    where
    scopePart = case setting.scope of
      EveryDeviceOf machine -> [ Tuple "machine" (CA.encode machineIdCodec machine) ]
      OneDevice device -> [ Tuple "device" (CA.encode deviceIdCodec device) ]
    rest =
      [ Tuple "config" (CA.encode configIdCodec setting.config)
      , Tuple "value" (CA.encode valueCodec setting.value)
      ]
  decode json = do
    o <- note (CA.TypeMismatch "Setting") (J.toObject json)
    scope <- case Object.lookup "machine" o, Object.lookup "device" o of
      Just machine, Nothing -> EveryDeviceOf <$> CA.decode machineIdCodec machine
      Nothing, Just device -> OneDevice <$> CA.decode deviceIdCodec device
      _, _ -> Left (CA.TypeMismatch "a setting names exactly one of machine or device")
    config <- note (CA.AtKey "config" CA.MissingValue) (Object.lookup "config" o) >>= CA.decode configIdCodec
    value <- note (CA.AtKey "value" CA.MissingValue) (Object.lookup "value" o) >>= CA.decode valueCodec
    pure { scope, config, value }

configIdCodec :: CA.JsonCodec ConfigId
configIdCodec = CA.prismaticCodec "ConfigId" (Just <<< ConfigId) (\(ConfigId c) -> c) CA.string

valueCodec :: CA.JsonCodec Value
valueCodec = Codec.codec' decode encode
  where
  encode = case _ of
    VNumber n -> J.fromNumber n
    VBoolean b -> J.fromBoolean b
    VString t -> J.fromString t
  wrong :: forall a. a -> Either CA.JsonDecodeError Value
  wrong = const (Left (CA.TypeMismatch "a number, a boolean or a string"))
  decode = J.caseJson wrong (Right <<< VBoolean) (Right <<< VNumber) (Right <<< VString) wrong wrong

-- | Body of `POST /api/protection`: the branches taken out at time zero
-- | (`forcedOut`, may be empty), and optionally the load factor (the API's
-- | default otherwise), whether every bus with load has an under-voltage
-- | relay (`underVoltage`, default true), and settings.
type ProtectionRequest =
  { forcedOut :: Array BranchId
  , loadFactor :: Maybe LoadFactor
  , underVoltage :: Maybe Boolean
  , settings :: Maybe (Array Setting)
  }

protectionRequestCodec :: CA.JsonCodec ProtectionRequest
protectionRequestCodec = CAR.object "ProtectionRequest"
  { forcedOut: CA.array branchIdCodec
  , loadFactor: CAR.optional loadFactorCodec
  , underVoltage: CAR.optional CA.boolean
  , settings: CAR.optional (CA.array settingCodec)
  }

-- | One device as it ran: its machine (an artifact's `id`, found in the
-- | report's `machines`), what it is attached to, and the settings that
-- | override that machine's defaults for it, one per config, by config id.
type DeviceLayout =
  { id :: DeviceId
  , machine :: MachineId
  , attachment :: Attachment
  , settings :: Array { config :: ConfigId, value :: Value }
  }

deviceLayoutCodec :: CA.JsonCodec DeviceLayout
deviceLayoutCodec = CAR.object "DeviceLayout"
  { id: deviceIdCodec
  , machine: machineIdCodec
  , attachment: attachmentCodec
  , settings: CA.array (CAR.object "DeviceSetting" { config: configIdCodec, value: valueCodec })
  }

-- | The answer to `POST /api/protection`. `machines` are the artifacts
-- | verbatim (Glassbox's own codec), so a reader has the labels and every
-- | state's deadline; `devices` say which runs where; `timeline` is the run
-- | (`Grid.Devices.Codec.timelineCodec`, `devices/README.md`, "Semantics").
type ProtectionReport =
  { caseName :: CaseName
  , loadFactor :: LoadFactor
  , forcedOut :: Array BranchId
  , underVoltage :: Boolean
  , machines :: Array Spec
  , devices :: Array DeviceLayout
  , timeline :: Timeline
  }

protectionReportCodec :: CA.JsonCodec ProtectionReport
protectionReportCodec = CAR.object "ProtectionReport"
  { caseName: caseNameCodec
  , loadFactor: loadFactorCodec
  , forcedOut: CA.array branchIdCodec
  , underVoltage: CA.boolean
  , machines: CA.array specCodec
  , devices: CA.array deviceLayoutCodec
  , timeline: timelineCodec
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
