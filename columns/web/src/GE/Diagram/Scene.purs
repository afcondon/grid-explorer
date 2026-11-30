-- | What the diagram shows, as plain values: one mark per branch and per
-- | bus, with every encoding already decided.
-- |
-- | Two scenes are built here, from the page's state: the N-1 analysis of
-- | the operating point, and a protection run at a cursor. The drawing
-- | (`GE.Diagram.Draw`) turns a scene into a HATS tree and decides nothing.
-- | The selection is not here: it is the page's (`GE.Component.App`), handed
-- | in as a `Focus`, and the scene only says what it emphasises.
module GE.Diagram.Scene
  ( Focus(..)
  , ColourBy(..)
  , LinePattern(..)
  , Emphasis(..)
  , Source(..)
  , LoadMark(..)
  , BranchMark
  , BusMark
  , Scene
  , analysisScene
  , protectionScene
  , outagesAffectingBus
  , linePatternLabel
  , emphasisLabel
  ) where

import Prelude

import Control.Alt ((<|>))
import Data.Array (elem, filter, find, mapMaybe, any)
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Set as Set
import Data.String (Pattern(..), split)
import Data.Array as Array
import GE.Diagram.Encoding (VoltageState, deadColour, loadingColour, severityWidth, unratedWidth, voltageColour, voltageState)
import GE.Diagram.Layout (Placement, Point, placementOf)
import GE.Protection.Timeline (DeviceNow, Moment, Run, formatTime)
import Grid.Api (ContingencyReport, OutageVerdict)
import Grid.Devices.Types (Attachment(..))
import Grid.Devices.Types as Devices
import Grid.Types (BranchId(..), BranchKind, BusId(..), BusState, BusType(..), NetworkState)

-- | What the page is pointing at or has selected.
data Focus
  = FocusBranch BranchId
  | FocusBus BusId

derive instance eqFocus :: Eq Focus

-- | Which loading the line colour shows in the analysis.
data ColourBy = LoadingNow | UnderContingency

derive instance eqColourBy :: Eq ColourBy

data LinePattern
  = Closed
  | Open -- the breaker is open: out of service
  | Dead -- closed, but in an island with no source: no flow

derive instance eqLinePattern :: Eq LinePattern

linePatternLabel :: LinePattern -> String
linePatternLabel = case _ of
  Closed -> "closed"
  Open -> "open"
  Dead -> "dead"

data Emphasis
  = Normal
  | Focused
  | Affected
  | Dimmed

derive instance eqEmphasis :: Eq Emphasis

emphasisLabel :: Emphasis -> String
emphasisLabel = case _ of
  Normal -> "normal"
  Focused -> "focused"
  Affected -> "affected"
  Dimmed -> "dimmed"

data Source = ExternalGrid | Generator

derive instance eqSource :: Eq Source

data LoadMark
  = Served
  | Shed
  | Lost

derive instance eqLoadMark :: Eq LoadMark

type BranchMark =
  { id :: BranchId
  , kind :: BranchKind
  , from :: Point
  , to :: Point
  , colour :: String
  , width :: Number
  , loadingPercent :: Maybe Number
  , pattern :: LinePattern
  , emphasis :: Emphasis
  , tag :: Maybe String
  }

type BusMark =
  { id :: BusId
  , placement :: Placement
  , fill :: Maybe String
  , voltagePu :: Maybe Number
  , voltageState :: Maybe VoltageState
  , emphasis :: Emphasis
  , source :: Maybe Source
  , load :: Maybe LoadMark
  , tag :: Maybe String
  }

type Scene =
  { branches :: Array BranchMark
  , buses :: Array BusMark
  }

-- =============================================================================
-- The N-1 analysis
-- =============================================================================

-- | The operating point, its lines coloured by the loading `colourBy` asks
-- | for and weighted by the verdict on taking each out.
-- |
-- | A focused outage emphasises the line taken out and what the verdict
-- | charges it with: the lines it overloads and the buses it cuts off or
-- | leaves under voltage. A focused bus emphasises the outages that do
-- | something to it.
analysisScene
  :: { network :: NetworkState
     , contingency :: Maybe ContingencyReport
     , colourBy :: ColourBy
     , focus :: Maybe Focus
     }
  -> Scene
analysisScene { network, contingency, colourBy, focus } =
  { branches: mapMaybe branch network.branches
  , buses: mapMaybe bus network.buses
  }
  where
  exposureOf id = contingency >>= \report -> find (\e -> e.branch == id) report.branches
  verdictOf id = contingency >>= \report -> find (\o -> o.outage == id) report.outages

  focusedVerdict = case focus of
    Just (FocusBranch id) -> verdictOf id
    _ -> Nothing
  busOutages = case focus, contingency of
    Just (FocusBus id), Just report -> map _.outage (outagesAffectingBus report id)
    _, _ -> []

  branch b = do
    from <- _.at <$> placementOf b.fromBus
    to <- _.at <$> placementOf b.toBus
    let
      exposure = exposureOf b.id
      loading = case colourBy of
        LoadingNow -> if b.inService && b.energised then Just b.loadingPercent else Nothing
        UnderContingency -> exposure >>= _.worstLoadingPercent
      pattern
        | not b.inService = Open
        | not b.energised = Dead
        | otherwise = Closed
    pure
      { id: b.id
      , kind: b.kind
      , from
      , to
      , colour: maybe deadColour loadingColour loading
      , width: maybe unratedWidth severityWidth (exposure >>= _.outageSeverity)
      , loadingPercent: loading
      , pattern
      , emphasis: branchEmphasis b.id
      , tag: Nothing
      }

  branchEmphasis id = case focus of
    Nothing -> Normal
    Just (FocusBranch focused)
      | focused == id -> Focused
      | maybe false (\v -> any (\o -> o.branch == id) v.overloads) focusedVerdict -> Affected
      | otherwise -> Dimmed
    Just (FocusBus _)
      | elem id busOutages -> Affected
      | otherwise -> Dimmed

  bus b = do
    placement <- placementOf b.id
    pure
      { id: b.id
      , placement
      , fill: if b.energised then Just (voltageColour b.voltagePu) else Nothing
      , voltagePu: if b.energised then Just b.voltagePu else Nothing
      , voltageState: if b.energised then Just (voltageState b.voltagePu) else Nothing
      , emphasis: busEmphasis b.id
      , source: sourceOf network b
      , load: if b.loadMw > 0.0 then Just (if b.energised then Served else Lost) else Nothing
      , tag: Nothing
      }

  busEmphasis id = case focus of
    Nothing -> Normal
    Just (FocusBus focused) -> if focused == id then Focused else Dimmed
    Just (FocusBranch focused) -> case focusedVerdict of
      Just verdict
        | elem id verdict.islandedBuses || any (\u -> u.bus == id) verdict.underVoltages -> Affected
      _ ->
        if maybe false (\b -> b.fromBus == id || b.toBus == id) (find (\b -> b.id == focused) network.branches) then Normal
        else Dimmed

sourceOf :: NetworkState -> BusState -> Maybe Source
sourceOf network b
  | b.busType == Slack = Just ExternalGrid
  | any (\g -> g.bus == b.id && not g.isSlack) network.generators || b.hasGenerator = Just Generator
  | otherwise = Nothing

-- | The outages whose verdict does something to a bus: cut it off, or leave
-- | it under a voltage limit.
outagesAffectingBus :: ContingencyReport -> BusId -> Array OutageVerdict
outagesAffectingBus report id =
  filter (\o -> elem id o.islandedBuses || any (\u -> u.bus == id) o.underVoltages) report.outages

-- =============================================================================
-- A protection run at a cursor
-- =============================================================================

-- | The network as the run had it just after the cursor's entry: breakers
-- | from the switching entries so far, flows and voltages from the last
-- | solve, devices from their moves so far.
protectionScene
  :: { network :: NetworkState
     , run :: Run
     , moment :: Moment
     , focus :: Maybe Focus
     }
  -> Scene
protectionScene { network, run, moment, focus } =
  { branches: mapMaybe branch network.branches
  , buses: mapMaybe bus network.buses
  }
  where
  frameBranch id = moment.frame >>= \frame -> find (\f -> f.branch == Devices.BranchId (unwrap id)) frame.branches
  frameBus id = moment.frame >>= \frame -> find (\f -> f.bus == Devices.BusId (unwrap id)) frame.buses

  deviceOn attachment = find (\d -> d.device.attachment == attachment) moment.devices

  branch b = do
    from <- _.at <$> placementOf b.fromBus
    to <- _.at <$> placementOf b.toBus
    let
      open = Set.member (Devices.BranchId (unwrap b.id)) moment.openBranches
      result = frameBranch b.id
      energised = maybe true _.energised result
      pattern
        | open = Open
        | not energised = Dead
        | otherwise = Closed
      loading = if pattern == Closed then map _.loadingPercent result else Nothing
    pure
      { id: b.id
      , kind: b.kind
      , from
      , to
      , colour: maybe deadColour loadingColour loading
      , width: unratedWidth
      , loadingPercent: loading
      , pattern
      , emphasis: emphasisFor (FocusBranch b.id)
      , tag: deviceOn (OnBranch (Devices.BranchId (unwrap b.id))) >>= deviceTag moment
      }

  bus b = do
    placement <- placementOf b.id
    let
      result = frameBus b.id
      energised = maybe b.energised _.energised result
      shed = Set.member (Devices.BusId (unwrap b.id)) moment.shedBuses
      voltage = if energised then map _.voltagePu result <|> Just b.voltagePu else Nothing
    pure
      { id: b.id
      , placement
      , fill: map voltageColour voltage
      , voltagePu: voltage
      , voltageState: map voltageState voltage
      , emphasis: emphasisFor (FocusBus b.id)
      , source: sourceOf network b
      , load:
          if b.loadMw <= 0.0 then Nothing
          else if shed then Just Shed
          else if not energised then Just Lost
          else Just Served
      , tag: deviceOn (OnBus (Devices.BusId (unwrap b.id))) >>= deviceTag moment
      }

  -- Nothing fades here: the run is the story, and all of it matters. The
  -- mark the pointer is on is focused, and what the current event is about
  -- (the line that switched, the bus that was shed or lost, the device that
  -- moved) is marked.
  emphasisFor mark = case focus of
    Just focused | focused == mark -> Focused
    _ -> if elem mark subjects then Affected else Normal

  subjects = case moment.entry of
    Nothing -> []
    Just entry -> case entry of
      Devices.DeviceMoved r -> deviceSubject r.device
      Devices.DeviceRefused r -> deviceSubject r.device
      Devices.BranchOpened r -> [ branchFocus r.branch ]
      Devices.BranchClosed r -> [ branchFocus r.branch ]
      Devices.LoadShed r -> [ busFocus r.bus ]
      Devices.BusesDeenergised r -> map busFocus r.buses
      Devices.BusesReenergised r -> map busFocus r.buses
      Devices.PowerFlowSolved _ -> []

  deviceSubject id = case find (\d -> d.id == id) run.answer.devices of
    Just { attachment: OnBranch branchId } -> [ branchFocus branchId ]
    Just { attachment: OnBus busId } -> [ busFocus busId ]
    Nothing -> []
  branchFocus (Devices.BranchId i) = FocusBranch (BranchId i)
  busFocus (Devices.BusId i) = FocusBus (BusId i)

-- | A device that is not resting in its initial state says what it is doing,
-- | in the artifact's words (the label up to its first comma), and how long
-- | its running timer has left.
deviceTag :: Moment -> DeviceNow -> Maybe String
deviceTag moment device
  | device.initial = Nothing
  | otherwise = Just (shortLabel device.stateLabel <> maybe "" timerText device.timer)
  where
  timerText timer =
    let
      Devices.Milliseconds due = timer.dueAt
      Devices.Milliseconds now = moment.time
    in
      " · " <> formatTime (Devices.Milliseconds (due - now))

shortLabel :: String -> String
shortLabel label = fromMaybe label (Array.head (split (Pattern ",") label))
