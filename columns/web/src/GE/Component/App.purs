-- | The Lab: the network as a single-line diagram, the N-1
-- | analysis drawn on it and listed beside it, the load factor, and a
-- | protection run to scrub through.
-- |
-- | **The selection lives here and only here.** The diagram is drawn by HATS
-- | from a scene (`GE.Diagram.Scene`) that is handed the focus; the drawing
-- | has no handlers and keeps no state. One listener on the diagram's box
-- | reads the `data-branch` or `data-bus` of what the pointer is on, and the
-- | outage list is ordinary Halogen. Either side changes the same two fields,
-- | `hovered` and `selected`, and both are drawn from them.
-- |
-- | **What it opens on.** The protection run of the exhibit's headline: line 9
-- | out at load factor 0.70 with under-voltage shedding off, the one single
-- | outage at 0.70 that makes a relay act. A sentence under the title says
-- | how quiet 0.70 otherwise is and where the busy operating points are.
module GE.Component.App where

import Prelude

import Control.Alt ((<|>))
import Data.Array (filter, find, length, mapMaybe, mapWithIndex, null)
import Data.Array as Array
import Data.Either (Either(..), either)
import Data.Foldable (for_)
import Data.Int (fromString, round, toNumber) as Int
import Data.Maybe (Maybe(..), fromMaybe, isJust, maybe)
import Data.Newtype (unwrap)
import Data.Number (floor, fromString)
import Data.Number.Format (fixed, toStringWith)
import Data.String (joinWith)
import Data.String as String
import Effect (Effect)
import Effect.Aff.Class (class MonadAff, liftAff)
import Effect.Class (liftEffect)
import GE.Data.Loader as Loader
import GE.Diagram.Draw (LegendMode(..), diagramTree, legendTrees)
import GE.Diagram.Scene (ColourBy(..), Focus(..), analysisScene, outagesAffectingBus, protectionScene)
import GE.Shell (Page(..), juliaArchiveUrl, labInstallUrl, masthead, pythonArchiveUrl, repositoryUrl)
import GE.Protection.Timeline (Moment, Run, describeEntry, endingText, entryCount, formatTime, instants, momentAt, runOf)
import GE.Types (AppPhase(..))
import Glassbox.Spec (ConfigId(..), Spec, Value(..))
import Grid.Api (Backend, ContingencyReport, MachineId, OutageVerdict, ProtectionRequest, Setting, SettingScope(..), machineIdOf, overcurrentRelay, underVoltageShedding)
import Grid.Devices.Types (Attachment(..))
import Grid.Devices.Types as Devices
import Grid.Types (BranchId(..), BranchState, BusId(..), LoadFactor(..), NetworkState, Severity(..))
import Halogen as H
import Halogen.HTML as HH
import Halogen.HTML.Events as HE
import Halogen.HTML.Properties as HP
import Hylograph.HATS.InterpreterTick (rerender)
import Web.DOM.Element as Element
import Web.DOM.ParentNode (QuerySelector(..))
import Web.Event.Event (Event)
import Web.Event.Event as Event
import Web.UIEvent.MouseEvent as MouseEvent

data View = AnalysisView | ProtectionView

derive instance eqView :: Eq View

data RunState
  = NoRun
  | Running
  | RunFailed String
  | HaveRun Run

type State =
  { phase :: AppPhase
  , backend :: Maybe Backend
  , loadFactor :: LoadFactor
  , network :: Maybe NetworkState
  , contingency :: Maybe ContingencyReport
  , colourBy :: ColourBy
  , view :: View
  , hovered :: Maybe Focus
  , selected :: Maybe Focus
  , protectionBranch :: BranchId
  , underVoltage :: Boolean
  , overrides :: Array Override
  , machines :: Array Spec
  , run :: RunState
  , asked :: Int
  , cursor :: Int
  , status :: String
  }

data Action
  = Initialize
  | SetLoadFactor String
  | SetColourBy ColourBy
  | SetView View
  | DiagramPointer Event
  | DiagramLeave
  | DiagramClick Event
  | PointOutage (Maybe BranchId)
  | SelectOutage BranchId
  | SetProtectionBranch String
  | SetUnderVoltage Boolean
  | SetOverride MachineId ConfigId Measure String
  | ResetOverrides
  | RunProtection
  | SetCursor Int
  | StepCursor Int
  | StepInstant Int

-- | The operating point the page opens at. The API's own default is the same
-- | figure; the page always sends its own, so the two cannot disagree.
initialLoadFactor :: LoadFactor
initialLoadFactor = LoadFactor 0.7

-- | The run the page opens on: line 9 out, shedding off. At 0.70 it is the
-- | only single outage that makes a relay act; with shedding off, line 39
-- | trips, recloses onto the overload and locks out. `check/api.py` and
-- | `check/page.mjs` both assert its figures.
headlineBranch :: BranchId
headlineBranch = BranchId 9

headlineUnderVoltage :: Boolean
headlineUnderVoltage = false

-- | A setting the visitor has changed from its machine's default, for every
-- | device running that machine.
type Override = { machine :: MachineId, config :: ConfigId, value :: Value }

-- | How a setting is shown and typed: the artifacts keep times in
-- | milliseconds, the page shows seconds.
data Measure = InSeconds | InPercent | AsCount

derive instance eqMeasure :: Eq Measure

-- | The settings the page offers, per machine: the knobs that change the
-- | story. Their defaults and long labels come from the artifacts in the
-- | answer, never from here.
type Offer = { machine :: MachineId, config :: ConfigId, measure :: Measure, name :: String }

-- | Pick-up and drop-out sit together: they must not cross, and the API
-- | refuses a run where they do (`Grid.Protection.configOrders`).
offers :: Array Offer
offers =
  [ { machine: overcurrentRelay, config: ConfigId "pickup-percent", measure: InPercent, name: "Picks up at" }
  , { machine: overcurrentRelay, config: ConfigId "dropout-percent", measure: InPercent, name: "Drops out below" }
  , { machine: overcurrentRelay, config: ConfigId "trip-delay-ms", measure: InSeconds, name: "Trip delay" }
  , { machine: overcurrentRelay, config: ConfigId "dead-time-ms", measure: InSeconds, name: "Dead time" }
  , { machine: overcurrentRelay, config: ConfigId "reclose-attempts", measure: AsCount, name: "Reclose attempts" }
  , { machine: underVoltageShedding, config: ConfigId "pickup-percent", measure: InPercent, name: "Picks up below" }
  , { machine: underVoltageShedding, config: ConfigId "dropout-percent", measure: InPercent, name: "Drops out at" }
  , { machine: underVoltageShedding, config: ConfigId "shed-delay-ms", measure: InSeconds, name: "Shed delay" }
  ]

diagramSelector :: String
diagramSelector = "#diagram"

component :: forall q i o m. MonadAff m => H.Component q i o m
component = H.mkComponent
  { initialState
  , render
  , eval: H.mkEval $ H.defaultEval
      { handleAction = handleAction
      , initialize = Just Initialize
      }
  }

initialState :: forall i. i -> State
initialState _ =
  { phase: Loading
  , backend: Nothing
  , loadFactor: initialLoadFactor
  , network: Nothing
  , contingency: Nothing
  , colourBy: UnderContingency
  , view: ProtectionView
  , hovered: Nothing
  , selected: Nothing
  , protectionBranch: headlineBranch
  , underVoltage: headlineUnderVoltage
  , overrides: []
  , machines: []
  , run: NoRun
  , asked: 0
  , cursor: 0
  , status: "Loading"
  }

focusOf :: State -> Maybe Focus
focusOf state = state.hovered <|> state.selected

currentRun :: State -> Maybe Run
currentRun state = case state.run of
  HaveRun run -> Just run
  _ -> Nothing

currentMoment :: State -> Maybe { run :: Run, moment :: Moment }
currentMoment state = currentRun state <#> \run -> { run, moment: momentAt run state.cursor }

-- =============================================================================
-- Render
-- =============================================================================

cls :: forall r i. String -> HP.IProp (class :: String | r) i
cls = HP.class_ <<< H.ClassName

render :: forall m. State -> H.ComponentHTML Action () m
render state = case state.phase of
  Loading ->
    HH.div [ cls "ge-app" ]
      [ masthead Lab
      , HH.p [ cls "ge-waiting" ] [ HH.text "Solving the network" ]
      ]
  NoApi ->
    HH.div [ cls "ge-app" ]
      [ masthead Lab
      , renderAway
      ]
  Error msg ->
    HH.div [ cls "ge-app" ]
      [ masthead Lab
      , HH.h2 [ cls "ge-error-title" ] [ HH.text "The API answered with an error" ]
      , HH.p [ HP.id "error-message" ] [ HH.text msg ]
      ]
  Ready ->
    HH.div [ cls "ge-app" ]
      [ masthead Lab
      , renderHeader state.backend
      , HH.main [ cls "ge-layout" ]
          [ HH.section [ cls "ge-figure" ]
              [ renderTabs state
              , HH.div
                  [ HP.id "diagram"
                  , cls "ge-diagram-box"
                  , HE.onMouseOver (DiagramPointer <<< MouseEvent.toEvent)
                  , HE.onMouseLeave (const DiagramLeave)
                  , HE.onClick (DiagramClick <<< MouseEvent.toEvent)
                  ]
                  []
              , HH.div [ HP.id "legend", cls "ge-legend-box" ]
                  [ HH.div [ HP.id "legend-loading" ] []
                  , HH.div [ HP.id "legend-lines" ] []
                  , HH.div [ HP.id "legend-voltage" ] []
                  , HH.div [ HP.id "legend-limits" ] []
                  , HH.div [ HP.id "legend-symbols" ] []
                  ]
              , HH.p [ HP.id "readout", cls "ge-readout" ] [ HH.text (readout state) ]
              , HH.p [ cls "ge-note" ]
                  [ HH.text "Numbers are pandapower's, from 0, as in the API and its README: MATPOWER's bus n is bus n − 1 here. Case30 as pandapower loads it is one 135 kV network with no transformers; the three shaded regions are its zones." ]
              ]
          , HH.aside [ cls "ge-side" ]
              ( [ renderOperatingPoint state ]
                  <> case state.view of
                    AnalysisView -> renderAnalysis state
                    ProtectionView -> renderProtection state
              )
          ]
      , HH.p [ HP.id "status", cls "ge-status" ] [ HH.text state.status ]
      ]

-- | The Lab with nothing answering at /api: the hosted copy of the site, or a
-- | static server. Not an error page. It says what the Lab is and why it is
-- | not here, shows a recording of it, says how to run it, and offers the
-- | replay. The run lines are the Python door's "Run the demo" (`py/index.html`,
-- | `#run`), and the Julia door's are named beside them (`jl/index.html`,
-- | `#run`); `check/page.mjs` holds them the same.
renderAway :: forall w i. HH.HTML w i
renderAway =
  HH.div [ cls "ge-away", HP.id "no-api" ]
    [ HH.header [ cls "ge-away-head" ]
        [ HH.h1 [ cls "ge-away-title" ] [ HH.text "The Lab runs on your own machine" ]
        , HH.hr [ cls "ge-away-rule" ]
        , HH.p [ cls "ge-away-claim", HP.id "no-api-sentence" ]
            [ HH.text "The Lab is the demo itself. It asks a power-flow library for every answer, pandapower in Python or PowerModels.jl in Julia, so it runs where they do: on your own machine. Nothing is wrong here; this copy of the site simply has no solver behind it." ]
        , HH.p [ cls "ge-away-links" ]
            [ HH.a [ cls "ge-away-primary", HP.href "#lab-run" ] [ HH.text "Run it yourself" ]
            , HH.a [ cls "ge-away-quiet", HP.href "../py/stepper/" ] [ HH.text "or try the replay in your browser" ]
            ]
        ]
    , HH.figure [ cls "ge-away-loop" ]
        [ HH.video
            [ HP.src "../video/lab-loop.mp4"
            , HP.poster "../images/lab-loop.jpg"
            , HP.width 1280
            , HP.height 630
            , HP.muted true
            , HP.autoplay true
            , HP.loop true
            , HP.attr (HH.AttrName "playsinline") ""
            , HP.attr (HH.AttrName "preload") "auto"
            , HP.attr (HH.AttrName "aria-describedby") "lab-loop-caption"
            ]
            []
        , HH.img
            [ cls "ge-away-still"
            , HP.src "../images/lab-loop.jpg"
            , HP.width 1280
            , HP.height 630
            , HP.alt "The Lab's N-1 view: the 30-bus network drawn as buses and lines, line 9 and line 39 in red, and beside it the load factor at 0.70 and the count 2 critical, 5 warning, 34 safe."
            ]
        , HH.figcaption [ HP.id "lab-loop-caption" ]
            [ HH.text "A recording of the Lab, running against pandapower. The load factor moves from 0.70 to 0.90 and back; each time pandapower solves the 41 outages again, PureScript judges them, and the network recolours." ]
        ]
    , HH.section [ cls "ge-away-section", HP.id "lab-run", HP.attr (HH.AttrName "aria-labelledby") "lab-run-title" ]
        [ HH.div [ cls "ge-away-num" ] [ HH.text "1" ]
        , HH.h2 [ HP.id "lab-run-title" ] [ HH.text "Run it yourself" ]
        , HH.p [ HP.id "lab-download" ]
            [ HH.text "The quickest way is a ready-to-run archive, already compiled: "
            , HH.a [ HP.href pythonArchiveUrl, HP.id "lab-download-python" ] [ HH.text "the Python demo" ]
            , HH.text ", which needs only Python 3.12, 3.13 or 3.14, or "
            , HH.a [ HP.href juliaArchiveUrl, HP.id "lab-download-julia" ] [ HH.text "the Julia demo" ]
            , HH.text ", which needs only Julia 1.13. Unpack it and run "
            , HH.code_ [ HH.text "python3 run.py" ]
            , HH.text " or "
            , HH.code_ [ HH.text "julia run.jl" ]
            , HH.text ". Or build it from source:"
            ]
        , HH.p_
            [ HH.text "The code is public: "
            , HH.a [ HP.href repositoryUrl, HP.id "lab-repository" ] [ HH.text "github.com/afcondon/grid-explorer" ]
            , HH.text ". For the Python demo, with pandapower, you need:"
            ]
        , HH.ul [ cls "ge-away-needs", HP.id "lab-needs" ]
            [ HH.li_ [ HH.code_ [ HH.text "spago" ], HH.text ", ", HH.code_ [ HH.text "purs" ], HH.text ", ", HH.code_ [ HH.text "node" ], HH.text " and ", HH.code_ [ HH.text "uv" ] ]
            , HH.li_ [ HH.text "a Pythia checkout with ", HH.code_ [ HH.text "purepy" ], HH.text " built (", HH.code_ [ HH.text "stack build" ], HH.text " there); give its path with ", HH.code_ [ HH.text "make PYTHIA=/path/to/Pythia" ] ]
            ]
        , HH.pre [ cls "ge-away-commands", HP.id "lab-commands" ]
            [ HH.code_
                [ HH.text
                    ( joinWith "\n"
                        [ "git clone " <> repositoryUrl
                        , "cd grid-explorer"
                        , "make          # Python environment, API, pages"
                        , "make run      # API on 127.0.0.1:3033, pages on http://localhost:3034"
                        ]
                    )
                ]
            ]
        , HH.p [ HP.id "lab-alive" ]
            [ HH.text "Then open "
            , HH.code_ [ HH.text "http://localhost:3034/lab/" ]
            , HH.text " and this page comes alive: move the load factor, take out any line, change every relay setting, and read N-1 over all 41 lines, each answer solved by pandapower as you ask. The "
            , HH.a [ HP.href labInstallUrl ] [ HH.text "README" ]
            , HH.text " has the rest."
            ]
        , HH.p [ HP.id "lab-julia" ]
            [ HH.text "Or the Julia demo, the same analysis with PowerModels.jl in pandapower’s place: "
            , HH.code_ [ HH.text "make web julia" ]
            , HH.text " and "
            , HH.code_ [ HH.text "make run-julia" ]
            , HH.text ", then "
            , HH.code_ [ HH.text "http://localhost:3036/lab/" ]
            , HH.text ". What each needs: "
            , HH.a [ HP.href "../py/#run", HP.id "lab-to-py-run" ] [ HH.text "the Python demo" ]
            , HH.text ", "
            , HH.a [ HP.href "../jl/#run", HP.id "lab-to-jl-run" ] [ HH.text "the Julia demo" ]
            , HH.text "."
            ]
        ]
    , HH.section [ cls "ge-away-section", HP.id "lab-onward", HP.attr (HH.AttrName "aria-labelledby") "lab-onward-title" ]
        [ HH.div [ cls "ge-away-num" ] [ HH.text "2" ]
        , HH.h2 [ HP.id "lab-onward-title" ] [ HH.text "Or, without installing anything" ]
        , HH.p_
            [ HH.text "The replay steps through runs of the demo in your browser, with pandapower’s answers recorded: the same PureScript, compiled to JavaScript." ]
        , HH.p [ cls "ge-away-links" ]
            [ HH.a [ cls "ge-away-primary", HP.href "../py/stepper/", HP.id "lab-to-replay" ] [ HH.text "Try the replay in your browser" ]
            , HH.a [ cls "ge-away-quiet", HP.href "../", HP.id "lab-to-overview" ] [ HH.text "Back to the overview" ]
            ]
        ]
    ]

-- | The opening lines. Which backend is answering is the API's to say
-- | (`Grid.Api.backendPath`): the same page runs over the Python demo and the
-- | Julia one.
renderHeader :: forall m. Maybe Backend -> H.ComponentHTML Action () m
renderHeader backend =
  HH.header [ cls "ge-header" ]
    [ HH.h1 [ cls "ge-title" ] [ HH.text "Lab" ]
    , HH.p [ cls "ge-lede", HP.id "lede" ]
        [ HH.text "N-1 contingency analysis and protection relays on case30, the MATPOWER 30-bus case as pandapower ships it (a modified IEEE 30-bus system). "
        , HH.span [ HP.id "backend" ] [ HH.text (maybe "" backendSentence backend) ]
        ]
    , HH.p [ cls "ge-model", HP.id "model-sentence" ]
        [ HH.text "The model is protection logic around a steady-state power flow: the network is solved again after each breaker operation. It is not a transient or stability simulation." ]
    , HH.p [ cls "ge-model", HP.id "operating-points" ]
        [ HH.text "At load factor 0.70, where the page opens, the relays are quiet: line 9 out is the only single outage that makes one act, and with under-voltage shedding on even that trips nothing. The run shown has shedding off. The relays get busy from 0.90, where about half the single outages set them going, and at 1.00 line 9 trips with nothing out at all." ]
    ]

renderTabs :: forall m. State -> H.ComponentHTML Action () m
renderTabs state =
  HH.div [ cls "ge-tabs", HP.attr (HH.AttrName "role") "tablist" ]
    [ tab AnalysisView "view-analysis" "N-1 analysis"
    , tab ProtectionView "view-protection" "Protection run"
    ]
  where
  tab view id label =
    HH.button
      [ HP.id id
      , cls (if state.view == view then "ge-tab ge-tab--active" else "ge-tab")
      , HE.onClick \_ -> SetView view
      ]
      [ HH.text label ]

renderOperatingPoint :: forall m. State -> H.ComponentHTML Action () m
renderOperatingPoint state =
  HH.section [ cls "ge-block" ]
    [ HH.h2 [ cls "ge-block-title" ] [ HH.text "Operating point" ]
    , HH.label [ cls "ge-slider" ]
        [ HH.span [ cls "ge-slider-label" ] [ HH.text "Load factor" ]
        , HH.input
            [ HP.type_ HP.InputRange
            , HP.id "load-factor"
            , HP.min 0.5
            , HP.max 1.2
            , HP.step (HP.Step 0.05)
            , HP.value (decimals 2 (unwrap state.loadFactor))
            , HE.onValueChange SetLoadFactor
            ]
        , HH.span [ HP.id "load-factor-value", cls "ge-figure-number" ] [ HH.text (decimals 2 (unwrap state.loadFactor)) ]
        ]
    , case state.network of
        Nothing -> HH.text ""
        Just network ->
          HH.dl [ cls "ge-facts" ]
            [ HH.dt_ [ HH.text "Load" ]
            , HH.dd [ HP.id "total-load" ] [ HH.text (megawatts network.totalLoadMw) ]
            , HH.dt_ [ HH.text "Generation" ]
            , HH.dd_ [ HH.text (megawatts network.totalGenMw) ]
            , HH.dt_ [ HH.text "Losses" ]
            , HH.dd_ [ HH.text (megawatts network.totalLossMw) ]
            ]
    ]

-- -----------------------------------------------------------------------------
-- The analysis
-- -----------------------------------------------------------------------------

renderAnalysis :: forall m. State -> Array (H.ComponentHTML Action () m)
renderAnalysis state =
  [ HH.section [ cls "ge-block" ]
      [ HH.h2 [ cls "ge-block-title" ] [ HH.text "N-1: every line out in turn" ]
      , HH.div [ cls "ge-switch", HP.attr (HH.AttrName "role") "radiogroup" ]
          [ HH.span [ cls "ge-switch-label" ] [ HH.text "Colour lines by" ]
          , switchButton "colour-now" LoadingNow "loading now"
          , switchButton "colour-n1" UnderContingency "worst under N-1"
          ]
      , case state.contingency of
          Nothing -> HH.p [ cls "ge-quiet" ] [ HH.text "Running N-1" ]
          Just report ->
            HH.div_
              [ HH.p [ HP.id "contingency-summary", cls "ge-counts" ]
                  [ count "critical" report.criticalCount
                  , count "warning" report.warningCount
                  , count "safe" report.safeCount
                  ]
              , HH.p [ HP.id "intact-summary", cls "ge-quiet" ] [ HH.text (intactText report) ]
              ]
      ]
  , case state.contingency of
      Nothing -> HH.text ""
      Just report ->
        HH.section [ cls "ge-block ge-block--list" ]
          [ HH.h2 [ cls "ge-block-title" ] [ HH.text "Outages, worst first" ]
          , HH.ol [ HP.id "outages", cls "ge-outages" ]
              (mapWithIndex (outageRow state report) report.outages)
          ]
  ]
  where
  switchButton id value label =
    HH.button
      [ HP.id id
      , cls (if state.colourBy == value then "ge-switch-option ge-switch-option--on" else "ge-switch-option")
      , HE.onClick \_ -> SetColourBy value
      ]
      [ HH.text label ]
  count severity n =
    HH.span [ cls ("ge-count ge-count--" <> severity), HP.attr (HH.AttrName "data-count") severity ]
      [ HH.strong_ [ HH.text (show n) ], HH.text (" " <> severity) ]

intactText :: ContingencyReport -> String
intactText report =
  "Nothing out: "
    <> (if null report.intact.overloads && null report.intact.underVoltages then "inside every limit" else show (length report.intact.overloads) <> " overloads, " <> show (length report.intact.underVoltages) <> " under-voltages")
    <> maybe "" (\m -> "; heaviest line at " <> percent m) report.intact.maxLoadingPercent
    <> maybe "" (\v -> "; lowest voltage " <> decimals 3 v <> " pu") report.intact.minVoltagePu
    <> "."

outageRow :: forall m. State -> ContingencyReport -> Int -> OutageVerdict -> H.ComponentHTML Action () m
outageRow state report index verdict =
  HH.li
    [ cls (joinWith " " ([ "ge-outage", "ge-outage--" <> severityLabel verdict.severity ] <> highlight))
    , HP.attr (HH.AttrName "data-outage") (show (unwrap verdict.outage))
    , HP.attr (HH.AttrName "data-severity") (severityLabel verdict.severity)
    , HE.onMouseEnter \_ -> PointOutage (Just verdict.outage)
    , HE.onMouseLeave \_ -> PointOutage Nothing
    , HE.onClick \_ -> SelectOutage verdict.outage
    ]
    [ HH.span [ cls "ge-outage-rank" ] [ HH.text (show (index + 1)) ]
    , HH.span [ cls "ge-outage-name" ]
        [ HH.text ("Line " <> show (unwrap verdict.outage))
        , HH.span [ cls "ge-outage-ends" ] [ HH.text (endsText state verdict.outage) ]
        ]
    , HH.span [ cls "ge-verdict" ] [ HH.text (severityLabel verdict.severity) ]
    , HH.span [ cls "ge-outage-reasons" ] [ HH.text (reasonsText report verdict) ]
    ]
  where
  highlight = case focusOf state of
    Just (FocusBranch id) | id == verdict.outage -> [ "is-focused" ]
    Just (FocusBus bus) | isJust (find (\o -> o.outage == verdict.outage) (outagesAffectingBus report bus)) -> [ "is-affected" ]
    _ -> []
    <> (if state.selected == Just (FocusBranch verdict.outage) then [ "is-selected" ] else [])

-- | Why an outage got its verdict, in words.
reasonsText :: ContingencyReport -> OutageVerdict -> String
reasonsText _ verdict
  | not verdict.converged = "The power flow does not solve."
  | otherwise =
      let
        overloads = map (\o -> "line " <> show (unwrap o.branch) <> " to " <> percent o.loadingPercent <> maybe "" (\i -> " (" <> percent i <> " intact)") o.intactLoadingPercent) verdict.overloads
        voltages = map (\u -> "bus " <> show (unwrap u.bus) <> " to " <> decimals 3 u.voltagePu <> " pu") verdict.underVoltages
        islanded =
          if null verdict.islandedBuses then []
          else [ "cuts off bus " <> joinWith ", " (map (show <<< unwrap) verdict.islandedBuses)
              <> (if verdict.loadLostMw > 0.0 then ": " <> megawatts verdict.loadLostMw <> " of load" else ": no load")
              <> (if verdict.generationLostMw > 0.0 then ", " <> megawatts verdict.generationLostMw <> " of generation stranded" else "")
              ]
        reasons = overloads <> voltages <> islanded
      in
        if null reasons then
          "Nothing over a limit" <> maybe "" (\m -> "; heaviest line " <> maybe "" (\b -> show (unwrap b) <> " ") verdict.worstLoadedBranch <> "at " <> percent m) verdict.maxLoadingPercent <> "."
        else capitalise (joinWith "; " reasons) <> "."

-- -----------------------------------------------------------------------------
-- The protection run
-- -----------------------------------------------------------------------------

renderProtection :: forall m. State -> Array (H.ComponentHTML Action () m)
renderProtection state =
  [ HH.section [ cls "ge-block" ]
      [ HH.h2 [ cls "ge-block-title" ] [ HH.text "Take a line out" ]
      , HH.p [ cls "ge-quiet" ]
          [ HH.text "Every line has an overcurrent relay that trips its breaker on overload and recloses it after a dead time. An under-voltage relay on a bus with load sheds the whole load. The relays are Glassbox machines; their settings are below." ]
      , HH.p [ cls "ge-quiet ge-caveat", HP.id "relay-caveat" ]
          [ HH.text "The settings are illustrative. The relays act on overload, not on faults: real overload protection is thermal and acts over minutes, and auto-reclose is for transient faults, so a real scheme would not reclose onto an overload that is still there. An island with no grid connection is lost here even if it holds generators." ]
      , HH.div [ cls "ge-run-controls" ]
          [ HH.label [ cls "ge-field" ]
              [ HH.span_ [ HH.text "Line" ]
              , HH.select [ HP.id "protection-branch", HE.onValueChange SetProtectionBranch ]
                  (map branchOption (maybe [] _.branches state.network))
              ]
          , HH.button [ HP.id "run-protection", cls "ge-button", HE.onClick \_ -> RunProtection ] [ HH.text "Run" ]
          ]
      , renderSettings state
      ]
  , case state.run of
      NoRun -> HH.p [ cls "ge-quiet" ] [ HH.text "Choose a line (or click one on the diagram) and run." ]
      Running -> HH.p [ cls "ge-quiet" ] [ HH.text "Running" ]
      RunFailed why -> HH.p [ HP.id "run-error", cls "ge-problem" ] [ HH.text why ]
      HaveRun run -> renderScrubber state run
  ]
  where
  branchOption b =
    HH.option
      [ HP.value (show (unwrap b.id)), HP.selected (b.id == state.protectionBranch) ]
      [ HH.text ("Line " <> show (unwrap b.id) <> " (bus " <> show (unwrap b.fromBus) <> "–" <> show (unwrap b.toBus) <> ")") ]

-- | The relays' settings, one group per machine, each with the machine's
-- | own default beside it (read from the artifact the API ran). A changed
-- | setting applies to the next run, not to the one shown.
renderSettings :: forall m. State -> H.ComponentHTML Action () m
renderSettings state =
  HH.div [ cls "ge-settings", HP.id "settings" ]
    ( map machineGroup [ overcurrentRelay, underVoltageShedding ]
        <>
          [ HH.p [ cls "ge-quiet", HP.id "settings-rule" ]
              [ HH.text "Pick-up and drop-out must not cross: an overcurrent relay picks up above the loading it drops out below, an under-voltage relay below the voltage it drops out at. Otherwise a relay could pick up on one solve, drop out on the next and rest past its pick-up, so the API refuses the run and says why." ]
          , HH.div [ cls "ge-settings-foot" ]
              [ HH.button [ HP.id "reset-settings", cls "ge-button ge-button--quiet", HE.onClick \_ -> ResetOverrides ] [ HH.text "Defaults" ]
              , HH.span [ cls "ge-quiet" ] [ HH.text "Changes apply to the next run." ]
              ]
          ]
    )
  where
  machineGroup machine = case find (\spec -> machineIdOf spec == machine) state.machines of
    Nothing -> HH.text ""
    Just spec ->
      HH.fieldset [ cls "ge-setting-group", HP.attr (HH.AttrName "data-machine") (unwrap machine) ]
        ( [ HH.legend [ cls "ge-setting-title" ] [ HH.text (machineTitle machine) ] ]
            <> (if machine == underVoltageShedding then [ sheddingSwitch ] else [])
            <> mapMaybe (field spec) (filter (\o -> o.machine == machine) offers)
        )
  sheddingSwitch =
    HH.label [ cls "ge-check" ]
      [ HH.input [ HP.type_ HP.InputCheckbox, HP.id "under-voltage", HP.checked state.underVoltage, HE.onChecked SetUnderVoltage ]
      , HH.span_ [ HH.text "On, at every bus with load" ]
      ]
  field spec offer = do
    declared <- find (\c -> c.id == offer.config) spec.config
    let
      current = maybe declared.default _.value (find (\o -> o.machine == offer.machine && o.config == offer.config) state.overrides)
      changed = current /= declared.default
    pure $
      HH.label [ cls ("ge-setting" <> if changed then " is-changed" else ""), HP.title declared.label ]
        [ HH.span [ cls "ge-setting-name" ] [ HH.text offer.name ]
        , HH.input
            [ HP.type_ HP.InputNumber
            , HP.id ("setting-" <> unwrap offer.machine <> "-" <> unwrapConfig offer.config)
            , cls "ge-setting-input"
            , HP.min 0.0
            , HP.step (HP.Step (stepOf offer.measure))
            , HP.value (shownValue offer.measure current)
            , HE.onValueChange (SetOverride offer.machine offer.config offer.measure)
            ]
        , HH.span [ cls "ge-setting-unit" ] [ HH.text (unitOf offer.measure) ]
        , HH.span [ cls "ge-setting-default" ] [ HH.text ("default " <> shownValue offer.measure declared.default) ]
        ]

machineTitle :: MachineId -> String
machineTitle machine
  | machine == overcurrentRelay = "Overcurrent relay, on every line"
  | machine == underVoltageShedding = "Under-voltage shedding"
  | otherwise = unwrap machine

unwrapConfig :: ConfigId -> String
unwrapConfig (ConfigId c) = c

stepOf :: Measure -> Number
stepOf = case _ of
  InSeconds -> 0.5
  InPercent -> 1.0
  AsCount -> 1.0

unitOf :: Measure -> String
unitOf = case _ of
  InSeconds -> "s"
  InPercent -> "%"
  AsCount -> ""

-- | A setting's value as the page shows it.
shownValue :: Measure -> Value -> String
shownValue measure = case _ of
  VNumber n -> case measure of
    InSeconds -> decimals 1 (n / 1000.0)
    InPercent -> decimals 0 n
    AsCount -> decimals 0 n
  VBoolean b -> if b then "yes" else "no"
  VString t -> t

-- | A value typed into a setting's field, in the artifact's own unit.
typedValue :: Measure -> String -> Maybe Value
typedValue measure raw = fromString raw <#> \n -> VNumber case measure of
  InSeconds -> Int.toNumber (Int.round (n * 1000.0))
  InPercent -> n
  AsCount -> floor n

-- | The settings a run used, in words: the request's, against the defaults
-- | of the artifacts it ran.
runSettingsText :: Run -> String
runSettingsText run = case fromMaybe [] run.request.settings of
  [] -> "Relays at their defaults."
  settings -> "Changed from the defaults: " <> joinWith "; " (map describe settings) <> "."
  where
  describe :: Setting -> String
  describe setting = case setting.scope of
    EveryDeviceOf machine ->
      let
        offer = find (\o -> o.machine == machine && o.config == setting.config) offers
        measure = maybe InPercent _.measure offer
        name = maybe (unwrapConfig setting.config) _.name offer
        default = find (\spec -> machineIdOf spec == machine) run.answer.machines >>= \spec -> find (\c -> c.id == setting.config) spec.config
      in
        machineShort machine <> " " <> String.toLower name <> " " <> withUnit measure setting.value
          <> maybe "" (\c -> " (default " <> withUnit measure c.default <> ")") default
    OneDevice (Devices.DeviceId device) -> device <> " " <> unwrapConfig setting.config
  withUnit measure value = shownValue measure value <> case unitOf measure of
    "" -> ""
    unit -> " " <> unit
  machineShort machine
    | machine == overcurrentRelay = "overcurrent"
    | machine == underVoltageShedding = "shedding"
    | otherwise = unwrap machine

renderScrubber :: forall m. State -> Run -> H.ComponentHTML Action () m
renderScrubber state run =
  HH.section [ cls "ge-block ge-block--list" ]
    [ HH.h2 [ cls "ge-block-title", HP.id "run-title" ]
        [ HH.text ("Line " <> joinWith ", " (map (\(Devices.BranchId b) -> show b) run.request.forcedOut) <> " out at time zero") ]
    , HH.p [ cls "ge-quiet", HP.id "run-conditions" ]
        [ HH.text
            ( "Load factor " <> decimals 2 (unwrap run.answer.loadFactor)
                <> ", under-voltage shedding " <> (if run.answer.underVoltage then "on" else "off")
                <> ". " <> runSettingsText run
            )
        ]
    , HH.div [ cls "ge-moment" ]
        [ HH.h3 [ cls "ge-subtitle" ] [ HH.text "At the event on the slider" ]
        , HH.div [ cls "ge-clock" ]
            [ HH.span [ HP.id "moment-time", cls "ge-clock-time" ] [ HH.text (formatTime moment.time) ]
            , HH.span [ HP.id "moment-entry", cls "ge-clock-entry" ] [ HH.text ("event " <> show (state.cursor + 1) <> " of " <> show total) ]
            ]
        , HH.input
            [ HP.type_ HP.InputRange
            , HP.id "scrubber"
            , cls "ge-scrubber"
            , HP.min 0.0
            , HP.max (Int.toNumber (total - 1))
            , HP.step (HP.Step 1.0)
            , HP.value (show state.cursor)
            , HE.onValueInput \raw -> SetCursor (fromMaybe state.cursor (Int.fromString raw))
            ]
        , HH.div [ cls "ge-steps" ]
            [ stepButton "previous-instant" "◀◀ instant" (StepInstant (-1))
            , stepButton "previous-entry" "◀ event" (StepCursor (-1))
            , stepButton "next-entry" "event ▶" (StepCursor 1)
            , stepButton "next-instant" "instant ▶▶" (StepInstant 1)
            ]
        , HH.dl [ cls "ge-facts", HP.id "moment-totals" ]
            ( case moment.frame of
                Nothing -> []
                Just frame ->
                  [ HH.dt_ [ HH.text "Served" ]
                  , HH.dd [ HP.id "moment-served" ] [ HH.text (megawatts frame.servedMw) ]
                  , HH.dt_ [ HH.text "Shed by relays" ]
                  , HH.dd [ HP.id "moment-shed" ] [ HH.text (megawatts frame.shedMw) ]
                  , HH.dt_ [ HH.text "Lost, no source" ]
                  , HH.dd [ HP.id "moment-lost" ] [ HH.text (megawatts frame.lostMw) ]
                  , HH.dt [ cls "ge-facts-total" ] [ HH.text "Not served so far" ]
                  , HH.dd [ HP.id "moment-unserved", cls "ge-facts-total" ] [ HH.text (megawatts (frame.shedMw + frame.lostMw)) ]
                  ]
            )
        ]
    , HH.div [ cls "ge-ending", HP.id "ending" ]
        [ HH.h3 [ cls "ge-subtitle" ] [ HH.text "How the run ends" ]
        , HH.p [ HP.id "termination" ] [ HH.text (endingText run.answer.timeline) ]
        , case Array.last run.answer.timeline.frames of
            Nothing -> HH.text ""
            Just frame ->
              HH.p [ HP.id "ending-totals", cls "ge-quiet" ]
                [ HH.text ("In the end " <> megawatts frame.servedMw <> " served, " <> megawatts frame.shedMw <> " shed, " <> megawatts frame.lostMw <> " lost.") ]
        ]
    , HH.ol [ HP.id "events", cls "ge-events" ]
        (mapWithIndex eventRow run.answer.timeline.entries)
    ]
  where
  total = entryCount run
  moment = momentAt run state.cursor
  stepButton id label action = HH.button [ HP.id id, cls "ge-button ge-button--quiet", HE.onClick \_ -> action ] [ HH.text label ]
  eventRow index entry =
    HH.li
      [ cls
          ( "ge-event"
              <> (if index == state.cursor then " is-current" else "")
              <> (if index > state.cursor then " is-future" else "")
          )
      , HP.attr (HH.AttrName "data-entry") (show index)
      , HE.onClick \_ -> SetCursor index
      ]
      [ HH.span [ cls "ge-event-time" ] [ HH.text (formatTime (Devices.entryTime entry)) ]
      , HH.span [ cls "ge-event-text" ] [ HH.text (describeEntry run entry) ]
      ]

-- -----------------------------------------------------------------------------
-- The readout: what is pointed at, in words
-- -----------------------------------------------------------------------------

readout :: State -> String
readout state = case focusOf state, state.network of
  Just focus, Just network -> case state.view, currentMoment state of
    ProtectionView, Just { moment } -> protectionReadout moment focus
    _, _ -> analysisReadout state network focus
  _, _ -> case state.view of
    AnalysisView -> "Point at a line or a bus, or at an outage in the list. Click to keep it."
    ProtectionView -> "Run a line out, then drag the slider or step through the events: the diagram is redrawn as the network was at that event."

analysisReadout :: State -> NetworkState -> Focus -> String
analysisReadout state network = case _ of
  FocusBranch id -> case find (\b -> b.id == id) network.branches of
    Nothing -> ""
    Just branch ->
      "Line " <> show (unwrap id) <> ", bus " <> show (unwrap branch.fromBus) <> "–" <> show (unwrap branch.toBus)
        <> ". Now " <> (if branch.inService && branch.energised then percent branch.loadingPercent else "no flow")
        <> " of its " <> decimals 0 branch.ratingMva <> " MVA rating."
        <> case state.contingency of
          Nothing -> ""
          Just report ->
            ( case find (\e -> e.branch == id) report.branches of
                Just exposure | Just worst <- exposure.worstLoadingPercent ->
                  " Under N-1 at most " <> percent worst <> maybe "" (\o -> ", with line " <> show (unwrap o) <> " out") exposure.worstOutage <> "."
                _ -> ""
            )
              <> case find (\o -> o.outage == id) report.outages of
                Just verdict -> " Taking it out: " <> severityLabel verdict.severity <> ". " <> reasonsText report verdict
                Nothing -> ""
  FocusBus id -> case find (\b -> b.id == id) network.buses of
    Nothing -> ""
    Just bus ->
      "Bus " <> show (unwrap id) <> ": " <> (if bus.energised then decimals 3 bus.voltagePu <> " pu" else "no voltage")
        <> (if bus.loadMw > 0.0 then ", " <> megawatts bus.loadMw <> " of load" else ", no load")
        <> "."
        <> case state.contingency of
          Nothing -> ""
          Just report -> case outagesAffectingBus report id of
            [] -> " No single outage cuts it off or takes it under a voltage limit."
            outages -> " Outages that cut it off or take it under a voltage limit: line " <> joinWith ", " (map (show <<< unwrap <<< _.outage) outages) <> "."

protectionReadout :: Moment -> Focus -> String
protectionReadout moment = case _ of
  FocusBranch (BranchId raw) ->
    let
      frameBranch = moment.frame >>= \f -> find (\b -> b.branch == Devices.BranchId raw) f.branches
      open = isJust (find (_ == Devices.BranchId raw) (Array.fromFoldable moment.openBranches))
    in
      "Line " <> show raw <> " at " <> formatTime moment.time <> ": "
        <> (if open then "open" else maybe "closed" (\b -> if b.energised then "closed, " <> percent b.loadingPercent else "closed, no source") frameBranch)
        <> "."
        <> deviceText (OnBranch (BranchId raw))
  FocusBus (BusId raw) ->
    let
      frameBus = moment.frame >>= \f -> find (\b -> b.bus == Devices.BusId raw) f.buses
    in
      "Bus " <> show raw <> " at " <> formatTime moment.time <> ": "
        <> maybe "" (\b -> if b.energised then decimals 3 b.voltagePu <> " pu, " <> megawatts b.servedMw <> " served" else "no source" <> if b.shed then ", load shed" else "") frameBus
        <> "."
        <> deviceText (OnBus (BusId raw))
  where
  deviceText attachment = case find (\d -> d.device.attachment == attachment) moment.devices of
    Nothing -> " No device."
    Just device ->
      " " <> unwrapDevice device.device.id <> ": " <> device.stateLabel
        <> maybe "" (\timer -> "; " <> timer.toCome <> " at " <> formatTime timer.dueAt) device.timer
        <> "."
  unwrapDevice (Devices.DeviceId d) = d

-- =============================================================================
-- Actions
-- =============================================================================

backendSentence :: Backend -> String
backendSentence b = "The analysis is PureScript compiled to " <> b.language <> " by " <> b.compiler <> "; " <> b.solver <> " solves the power flows."

handleAction :: forall o m. MonadAff m => Action -> H.HalogenM State Action () o m Unit
handleAction = case _ of
  -- The network, then the headline run (quick, and what the page opens
  -- on), then N-1 (slower), each drawn as it arrives.
  Initialize -> do
    loadFactor <- H.gets _.loadFactor
    liftAff (Loader.fetchNetwork loadFactor) >>= case _ of
      Left Loader.Unreachable -> H.modify_ _ { phase = NoApi }
      Left err -> H.modify_ _ { phase = Error (Loader.failureText err) }
      Right network -> do
        -- An API from before `/api/backend` answers everything else; the
        -- page then names no backend rather than refuse to open.
        backend <- either (const Nothing) Just <$> liftAff Loader.fetchBackend
        H.modify_ _ { phase = Ready, backend = backend, network = Just network, status = "Running the protection" }
        redraw
        runProtection AtTheEnd
        fetchContingency loadFactor

  -- A new operating point is a new experiment: the picture is re-solved,
  -- and the N-1 and the protection run, which were for the old one, go.
  SetLoadFactor raw -> for_ (fromString raw) \factor -> do
    let loadFactor = LoadFactor factor
    H.modify_ _ { loadFactor = loadFactor, status = "Solving", contingency = Nothing, run = NoRun, cursor = 0 }
    redraw
    liftAff (Loader.fetchNetwork loadFactor) >>= case _ of
      Left err -> whenCurrent loadFactor (H.modify_ _ { status = "Error: " <> Loader.failureText err })
      Right network -> whenCurrent loadFactor do
        H.modify_ _ { network = Just network, status = "Running N-1" }
        redraw
        fetchContingency loadFactor

  SetColourBy colourBy -> do
    H.modify_ _ { colourBy = colourBy }
    redraw

  SetView view -> do
    H.modify_ _ { view = view }
    redraw

  DiagramPointer event -> do
    target <- liftEffect (markUnder event)
    state <- H.get
    when (state.hovered /= target) do
      H.modify_ _ { hovered = target }
      redraw

  DiagramLeave -> do
    state <- H.get
    when (isJust state.hovered) do
      H.modify_ _ { hovered = Nothing }
      redraw

  DiagramClick event -> do
    target <- liftEffect (markUnder event)
    H.modify_ \s -> case target of
      Just (FocusBranch id) -> select (FocusBranch id) s
      Just focus -> s { selected = if s.selected == Just focus then Nothing else Just focus }
      Nothing -> s { selected = Nothing }
    redraw

  PointOutage target -> do
    H.modify_ _ { hovered = map FocusBranch target }
    redraw

  SelectOutage id -> do
    H.modify_ (select (FocusBranch id))
    redraw

  SetProtectionBranch raw -> for_ (Int.fromString raw) \id ->
    H.modify_ _ { protectionBranch = BranchId id }

  SetUnderVoltage on -> H.modify_ _ { underVoltage = on }

  SetOverride machine config measure raw -> for_ (typedValue measure raw) \value -> do
    state <- H.get
    let
      default = find (\spec -> machineIdOf spec == machine) state.machines >>= \spec -> find (\c -> c.id == config) spec.config
      others = filter (\o -> not (o.machine == machine && o.config == config)) state.overrides
      kept = if map _.default default == Just value then others else others <> [ { machine, config, value } ]
    H.modify_ _ { overrides = kept }

  ResetOverrides -> H.modify_ _ { overrides = [] }

  RunProtection -> runProtection AtTheStart

  SetCursor index -> moveCursor (const index)

  StepCursor delta -> moveCursor (_ + delta)

  StepInstant direction -> do
    state <- H.get
    for_ (currentRun state) \run -> do
      let
        marks = instants run
        here = find (\i -> i.first <= state.cursor && state.cursor <= i.final) marks
        target =
          if direction > 0 then map _.final (find (\i -> i.first > state.cursor) marks)
          else map _.final (Array.last (filter (\i -> maybe true (\h -> i.final < h.first) here) marks))
      for_ target \index -> moveCursor (const index)

  where
  select focus s =
    s
      { selected = if s.selected == Just focus then Nothing else Just focus
      , protectionBranch = case focus of
          FocusBranch id -> id
          FocusBus _ -> s.protectionBranch
      }

  moveCursor change = do
    state <- H.get
    for_ (currentRun state) \run -> do
      let index = clampInt 0 (entryCount run - 1) (change state.cursor)
      when (index /= state.cursor) do
        H.modify_ _ { cursor = index }
        redraw

-- | Where the slider stands when a run arrives.
data Landing = AtTheStart | AtTheEnd

-- | Run the protection with the page's line, switch and settings, at its
-- | load factor. Settings that equal a machine's default are not sent.
runProtection :: forall o m. MonadAff m => Landing -> H.HalogenM State Action () o m Unit
runProtection landing = do
  state <- H.modify \s -> s { run = Running, view = ProtectionView, status = "Running the protection", asked = s.asked + 1 }
  redraw
  let
    request :: ProtectionRequest
    request =
      { forcedOut: [ state.protectionBranch ]
      , loadFactor: Just state.loadFactor
      , underVoltage: Just state.underVoltage
      , settings:
          if null state.overrides then Nothing
          else Just (map (\o -> { scope: EveryDeviceOf o.machine, config: o.config, value: o.value }) state.overrides)
      }
  answer <- liftAff (Loader.fetchProtection request)
  -- The run is for the operating point it was asked at, and only the last
  -- run asked for is shown: an earlier one answered late is dropped, as an
  -- N-1 answer for a load factor the slider has left is.
  latest <- H.gets _.asked
  when (latest == state.asked) $ whenCurrent state.loadFactor do
    case answer of
      Left why -> H.modify_ _ { run = RunFailed (Loader.failureText why), status = "The protection run failed" }
      Right report ->
        let
          run = runOf request report
          cursor = case landing of
            AtTheStart -> 0
            AtTheEnd -> entryCount run - 1
        in
          H.modify_ _ { run = HaveRun run, machines = report.machines, cursor = max 0 cursor, status = "Protection run: " <> show (entryCount run) <> " events" }
    redraw

-- | N-1 at a load factor, kept only if the slider is still there.
fetchContingency :: forall o m. MonadAff m => LoadFactor -> H.HalogenM State Action () o m Unit
fetchContingency loadFactor =
  liftAff (Loader.fetchContingency loadFactor) >>= case _ of
    Left err -> whenCurrent loadFactor (H.modify_ _ { status = "Error: " <> Loader.failureText err })
    Right report -> whenCurrent loadFactor do
      H.modify_ _ { contingency = Just report, status = "Solved at load factor " <> decimals 2 (unwrap loadFactor) }
      redraw

-- | An answer is for the load factor it was asked at. If the slider has
-- | moved since, it describes a network no longer on the page, and is dropped.
whenCurrent :: forall o m. LoadFactor -> H.HalogenM State Action () o m Unit -> H.HalogenM State Action () o m Unit
whenCurrent asked action = do
  current <- H.gets _.loadFactor
  when (current == asked) action

-- | Draw the diagram and its legend from the state. Called after every
-- | change; HATS keeps the elements and re-sets what moved.
redraw :: forall o m. MonadAff m => H.HalogenM State Action () o m Unit
redraw = do
  state <- H.get
  case state.phase, state.network of
    Ready, Just network -> liftEffect do
      let
        focus = focusOf state
        scene = case state.view, currentMoment state of
          ProtectionView, Just { run, moment } -> protectionScene { network, run, moment, focus }
          _, _ -> analysisScene { network, contingency: state.contingency, colourBy: state.colourBy, focus }
        legend = case state.view, currentRun state of
          ProtectionView, Just _ -> ProtectionLegend
          _, _ -> AnalysisLegend
      void $ rerender diagramSelector (diagramTree "Single-line diagram of case30" scene)
      let parts = legendTrees legend (shedPickup state)
      void $ rerender "#legend-loading" parts.loading
      void $ rerender "#legend-lines" parts.lines
      void $ rerender "#legend-voltage" parts.voltage
      void $ rerender "#legend-limits" parts.limits
      void $ rerender "#legend-symbols" parts.symbols
    _, _ -> pure unit

-- | The bus or branch under the pointer, from the `data-` attribute its
-- | mark carries.
markUnder :: Event -> Effect (Maybe Focus)
markUnder event = case Event.target event >>= Element.fromEventTarget of
  Nothing -> pure Nothing
  Just element -> do
    mark <- Element.closest (QuerySelector "[data-branch], [data-bus]") element
    case mark of
      Nothing -> pure Nothing
      Just found -> do
        branch <- Element.getAttribute "data-branch" found
        bus <- Element.getAttribute "data-bus" found
        pure $ map (FocusBranch <<< BranchId) (branch >>= Int.fromString)
          <|> map (FocusBus <<< BusId) (bus >>= Int.fromString)

-- =============================================================================
-- Words and numbers
-- =============================================================================

endsText :: State -> BranchId -> String
endsText state id = case state.network >>= \n -> find (\b -> b.id == id) n.branches of
  Just (b :: BranchState) -> "bus " <> show (unwrap b.fromBus) <> "–" <> show (unwrap b.toBus)
  Nothing -> ""

severityLabel :: Severity -> String
severityLabel = case _ of
  Critical -> "critical"
  Warning -> "warning"
  Safe -> "safe"

lowerFirst :: String -> String
lowerFirst s = String.toLower (String.take 1 s) <> String.drop 1 s

capitalise :: String -> String
capitalise s = String.toUpper (String.take 1 s) <> String.drop 1 s

percent :: Number -> String
percent n = decimals 1 n <> " %"

megawatts :: Number -> String
megawatts n = decimals 2 n <> " MW"

decimals :: Int -> Number -> String
decimals n = toStringWith (fixed n)

clampInt :: Int -> Int -> Int -> Int
clampInt low high n = max low (min high n)

-- | The under-voltage relay's pick-up, in per unit, that the diagram is
-- | drawn under: the run's machine-wide setting if it has one, else the
-- | artifact's default.
shedPickup :: State -> Maybe Number
shedPickup state = map (_ / 100.0) (fromRun <|> fromArtifact)
  where
  pickup = ConfigId "pickup-percent"
  number = case _ of
    VNumber n -> Just n
    _ -> Nothing
  fromRun = currentRun state >>= \run ->
    find (\s -> s.scope == EveryDeviceOf underVoltageShedding && s.config == pickup) (fromMaybe [] run.request.settings)
      >>= (number <<< _.value)
  fromArtifact = find (\spec -> machineIdOf spec == underVoltageShedding) state.machines
    >>= \spec -> find (\c -> c.id == pickup) spec.config
    >>= (number <<< _.default)
