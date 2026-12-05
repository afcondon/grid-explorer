-- | The Stepper: a protection run, one event at a time, in the browser.
-- | Visitors read it as "The Relays", a teaching page that leads through
-- | one thing at a time: a panel over the page on a cold visit (what the
-- | page is, then Start), the run chooser, the transport bar (sticky), the
-- | network, every event, and the machine beside them. How the replay works
-- | is static HTML below the app (the page's `index.html`, `#how`).
-- |
-- | Nothing here asks a server. The relays run in the page: the device
-- | artifacts (`data/machines/`), decoded and run by the same PureScript
-- | simulation the API runs under purepy (`Grid.Stepper.runFrom`, which is
-- | `Grid.Protection.protect`), against a solver's answers recorded for
-- | the stepper's scenarios, one file per load factor (`data/lf-NNN.json`,
-- | loaded when that load factor is first shown). Whose answers they are,
-- | pandapower's or PowerModels', is the page's to say (`GE.Shell.Replay`,
-- | the component's input): the two replays are this one app over two
-- | `data/` directories. A state whose power flows
-- | were not recorded says so, and points at the Lab.
-- |
-- | **What it shows.** The steps are the thing to press, in a bar that
-- | stays at the top with one line on what just happened. Under it the
-- | single-line diagram as the network was at that event (`GE.Diagram.*`,
-- | shared with the Lab), then every event: the lanes (`GE.Stepper.Lanes`)
-- | and the list, the current row opened out with the event in words
-- | (`GE.Stepper.Narrative`). Beside them, quieter, the state machine of one
-- | device (`Glassbox.Draw.Machine`): the device of the current event,
-- | unless a lane is clicked to keep one.
-- |
-- | **What it opens on.** Line 9 out at load factor 0.70, shedding off, the
-- | relays at their defaults: the Lab's opening run. At the default
-- | operating point it is the one single outage that moves a relay, and in
-- | nine seconds it walks the overcurrent relay through every one of its
-- | deadlines: line 39 picks up, trips at 2.0 s, recloses at 7.0 s onto the
-- | same overload, and locks out at 9.0 s, and bus 7 is lost.
-- |
-- | The state is in the URL's fragment (`#out=9&lf=070&shedding=off&preset=defaults`,
-- | `Grid.Stepper.scenarioKey`), so a step can be linked to.
module GE.Stepper.App
  ( component
  ) where

import Prelude

import Control.Alt ((<|>))
import Data.Argonaut.Core (Json)
import Data.Array (filter, find, length, mapMaybe, mapWithIndex, null)
import Data.Array as Array
import Data.Codec.Argonaut as CA
import Data.Either (Either(..), either, hush)
import Data.Foldable (for_, traverse_)
import Data.Int (toNumber)
import Data.Int as Int
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, isJust, maybe)
import Data.Newtype (unwrap)
import Data.Number.Format (fixed, toStringWith)
import Data.String (Pattern(..), joinWith, split, stripPrefix)
import Data.String as String
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Aff (Milliseconds(..), delay)
import Effect.Aff.Class (class MonadAff, liftAff)
import Effect.Class (liftEffect)
import Effect.Exception (try)
import Foreign (unsafeToForeign)
import GE.Diagram.Draw (LegendMode(..), diagramTree, legendTrees)
import GE.Diagram.Scene (Focus(..), protectionScene)
import GE.Protection.Timeline (Moment, Run, describeEntry, endingText, entryCount, formatTime, machineFor, momentAt, runOf)
import GE.Shell (Page(..), Replay, labInstallUrl, mastheadWith, replayAbsent, replayLab, replayRun, replaySolver)
import GE.Stepper.Data (fetchMachines, fetchRecording)
import GE.Stepper.Lanes (Lane, lanesOf, lanesTree)
import GE.Stepper.Narrative (configuredWorld, deviceName, possessive, shortLabel, storyAt, subjectAt)
import Glassbox.Draw.Machine (Direction(..), Highlight, Laid, LayoutOptions, Style, configured, defaultLayoutOptions, defaultStyle, fittedLayout, machineKey, machineTree)
import Glassbox.Spec (ConfigId(..), Spec, Value(..), deadlineFor)
import Grid.Api (DeviceLayout, ProtectionRequest, underVoltageShedding, machineIdOf)
import Grid.Devices.Types (DeviceId(..), Entry(..), Milliseconds(..)) as Devices
import Grid.Devices.Types (Attachment(..), entryTime)
import Grid.Protection (Machines, describeProblem)
import Grid.Solver (solveSpecCodec)
import Grid.Stepper (Preset(..), Recording, RunOutcome(..), Scenario, loadFactorFromName, loadFactorName, networkFrom, presetFromName, presetName, presetSettings, presetTitle, presets, runFrom, scenarioKey, stepperLoadFactors)
import Grid.Transcript (ReplayFailure)
import Grid.Transcript as Transcript
import Grid.Types (BranchId(..), BusId(..), LoadFactor(..), NetworkState)
import Halogen as H
import Halogen.HTML as HH
import Halogen.HTML.Events as HE
import Halogen.HTML.Properties as HP
import Halogen.Query.Event (eventListener)
import Hylograph.HATS.InterpreterTick (rerender)
import Web.DOM.Element as Element
import Web.DOM.Node as Node
import Web.DOM.ParentNode (QuerySelector(..), querySelector)
import Web.Event.Event (Event, EventType(..))
import Web.Event.Event as Event
import Web.HTML (window)
import Web.HTML.HTMLDialogElement (HTMLDialogElement)
import Web.HTML.HTMLDialogElement as Dialog
import Web.HTML.HTMLDocument as HTMLDocument
import Web.HTML.HTMLElement as HTMLElement
import Web.HTML.History (DocumentTitle(..), URL(..), replaceState)
import Web.HTML.Location (hash)
import Web.HTML.Window (document, history, location)
import Web.HTML.Window as Window
import Web.Storage.Storage as Storage
import Web.UIEvent.KeyboardEvent as KeyboardEvent
import Web.UIEvent.MouseEvent as MouseEvent
import Web.UIEvent.UIEvent as UIEvent

-- =============================================================================
-- State
-- =============================================================================

-- | A run on screen, with what is derived from it once.
type Shown =
  { run :: Run
  , network :: NetworkState
  , lanes :: Array Lane
  , until :: Int
  , machineViews :: Array MachineView
  }

-- | One machine as its devices in this run are configured. It is laid out
-- | when drawn, for the width its box has.
type MachineView =
  { key :: String
  , spec :: Spec
  }

data Showing
  = Waiting String
  | Shows Shown
  | NotRecorded String
  | Broken String

type State =
  { replay :: Replay
  , machines :: Maybe Machines
  , recordings :: Map String Recording
  , scenario :: Scenario
  , showing :: Showing
  , cursor :: Int
  , pinned :: Maybe Devices.DeviceId
  , playing :: Maybe H.ForkId
  , hovered :: Maybe Focus
  , laidOut :: Map String Laid
  , panel :: Boolean
  , choosing :: Boolean
  }

data Action
  = Initialize
  | KeyPressed KeyboardEvent.KeyboardEvent
  | ChooseOutage String
  | ChooseLoadFactor LoadFactor
  | ChooseShedding Boolean
  | ChoosePreset Preset
  | BackToOpening
  | SetCursor Int
  | Step Int
  | StepToEnd
  | TogglePlay
  | Advance
  | LanesClick Event
  | DiagramPointer Event
  | DiagramLeave
  | DiagramClick Event
  | Resized
  | OpenPanel
  | ClosePanel
  | PanelClosed
  | PanelClick Event
  | StartReplay MouseEvent.MouseEvent
  | ToggleChooser
  | HashChanged

-- | Line 9 out at 0.70, shedding off, defaults: see the module header.
opening :: Scenario
opening = { forcedOut: [ BranchId 9 ], loadFactor: LoadFactor 0.7, shedding: false, preset: Defaults }

component :: forall q o m. MonadAff m => H.Component q Replay o m
component = H.mkComponent
  { initialState: \replay ->
      { replay
      , machines: Nothing
      , recordings: Map.empty
      , scenario: opening
      , showing: Waiting "Loading the relays"
      , cursor: 0
      , pinned: Nothing
      , playing: Nothing
      , hovered: Nothing
      , laidOut: Map.empty
      , panel: false
      , choosing: false
      }
  , render
  , eval: H.mkEval $ H.defaultEval { handleAction = handleAction, initialize = Just Initialize }
  }

-- =============================================================================
-- Render
-- =============================================================================

cls :: forall r i. String -> HP.IProp (class :: String | r) i
cls = HP.class_ <<< H.ClassName

render :: forall m. State -> H.ComponentHTML Action () m
render state =
  HH.div [ cls "ge-app st-app" ]
    [ mastheadWith (Stepper state.replay)
        [ HH.button
            [ HP.id "about-open", HP.type_ HP.ButtonButton, cls "st-about-open", HE.onClick \_ -> OpenPanel ]
            [ HH.text "About" ]
        ]
    , renderPanel state
    , HH.h1 [ cls "st-hidden" ] [ HH.text "The Relays" ]
    , renderBar state
    , case state.showing of
        Waiting words -> HH.p [ cls "ge-waiting", HP.id "status" ] [ HH.text words ]
        Broken why -> HH.p [ cls "ge-problem", HP.id "broken" ] [ HH.text why ]
        NotRecorded why -> renderNotRecorded state.replay why
        Shows shown -> renderShown state shown
    ]

-- | The opening panel: the page's name and what it is, for someone who has
-- | not met a relay, over the page while the replay loads. A native
-- | `<dialog>`, opened with `showModal` (so the page behind is inert, focus
-- | is held inside it and Escape closes it), and closed by its ×, by a click
-- | outside it, or by Start, which appears once the replay is in.
renderPanel :: forall m. State -> H.ComponentHTML Action () m
renderPanel state =
  HH.dialog
    [ HP.ref panelRef
    , HP.id "about-panel"
    , cls "st-panel"
    , HP.attr (HH.AttrName "aria-labelledby") "about-title"
    , HP.attr (HH.AttrName "aria-describedby") "about"
    , HE.handler (EventType "close") (const PanelClosed)
    , HE.onClick (PanelClick <<< MouseEvent.toEvent)
    ]
    [ HH.div [ cls "st-panel-body" ]
        [ HH.button
            [ HP.id "about-close", HP.type_ HP.ButtonButton, cls "st-panel-close", HP.attr (HH.AttrName "aria-label") "Close", HE.onClick \_ -> ClosePanel ]
            [ HH.text "×" ]
        , HH.h2 [ HP.id "about-title", cls "st-panel-name" ] [ HH.text "The Relays" ]
        , HH.p [ HP.id "about", cls "st-about" ]
            [ HH.text "A small power grid: 30 buses (the points where lines meet; think of substations) joined by 41 lines. Take one line out and the other lines must carry its power, and some may be overloaded. A relay on each line trips it if the overload lasts too long, may try to reclose it, and locks it out if the overload is still there." ]
        , HH.p [ HP.id "about-vary", cls "st-panel-vary" ]
            [ HH.text
                ( "You choose the line that goes out, how heavily the grid is loaded, whether low voltage may shed load, and the relays' settings: the "
                    <> showCount (41 * length stepperLoadFactors * 2 * length presets)
                    <> " runs that were recorded. Then step through what happens, one event at a time."
                )
            ]
        , HH.div [ cls "st-panel-foot" ]
            [ case state.showing of
                Waiting _ -> HH.p [ HP.id "about-loading", cls "st-panel-loading", HP.attr (HH.AttrName "role") "status" ] [ HH.text "Loading the replay…" ]
                _ ->
                  HH.button
                    [ HP.id "about-start", HP.type_ HP.ButtonButton, cls "ge-button st-panel-start", HE.onClick StartReplay ]
                    [ HH.text "Start" ]
            ]
        ]
    ]

panelRef :: H.RefLabel
panelRef = H.RefLabel "about-panel"

-- | A count as the pages write one, with a thousands comma: 2,624.
showCount :: Int -> String
showCount n
  | n >= 1000 = show (n / 1000) <> "," <> String.drop 1 (show (1000 + n `mod` 1000))
  | otherwise = show n

-- | The top of the page is the transport and nothing else: the time, the
-- | event count, the five steps and the scrubber. The run being shown is one
-- | quiet line at the right-hand end, with "Change run", which opens the four
-- | choices under the bar (choosing one closes them). At the last event the
-- | invitation reads "Try another run", and is a little louder.
renderBar :: forall m. State -> H.ComponentHTML Action () m
renderBar state =
  HH.section
    [ cls "st-transport-bar"
    , HP.id "transport"
    , HP.tabIndex (-1)
    , HP.attr (HH.AttrName "aria-label") "Step through the run"
    ]
    ( [ HH.div [ cls "st-transport" ]
          ( ( case state.showing of
                Shows shown -> transportControls state shown
                _ -> []
            )
              <> [ runLine ]
          )
      ]
        <> ( case state.showing of
              Shows shown -> [ scrubber state shown ]
              _ -> []
          )
        <> (if state.choosing then [ HH.div [ HP.id "chooser", cls "st-chooser" ] [ renderControls state ] ] else [])
    )
  where
  atEnd = case state.showing of
    Shows shown -> state.cursor >= entryCount shown.run - 1
    _ -> false
  runLine =
    HH.div [ cls "st-run" ]
      [ HH.p [ HP.id "story-title", cls "st-run-summary" ] [ HH.text (titleOf state.scenario) ]
      , HH.button
          [ HP.id "change-run"
          , HP.type_ HP.ButtonButton
          , cls (if atEnd && not state.choosing then "st-change st-change--invite" else "st-change")
          , HP.attr (HH.AttrName "aria-expanded") (if state.choosing then "true" else "false")
          , HP.attr (HH.AttrName "aria-controls") "chooser"
          , HE.onClick \_ -> ToggleChooser
          ]
          [ HH.text (if state.choosing then "Close" else if atEnd then "Try another run" else "Change run") ]
      ]

transportControls :: forall m. State -> Shown -> Array (H.ComponentHTML Action () m)
transportControls state shown =
  [ HH.div [ cls "st-clock" ]
      [ HH.span [ HP.id "clock", cls "ge-clock-time" ] [ HH.text (formatTime moment.time) ]
      , HH.span [ HP.id "event-count", cls "ge-clock-entry" ] [ HH.text ("event " <> show (state.cursor + 1) <> " of " <> show total) ]
      ]
  , HH.div [ cls "st-buttons" ]
      [ stepButton "step-first" "First event" "⏮" (SetCursor 0)
      , stepButton "step-back" "Previous event" "◀" (Step (-1))
      , HH.button
          [ HP.id "play", cls "ge-button st-play", HP.title (if playing then "Pause" else "Play"), HE.onClick \_ -> TogglePlay ]
          [ HH.text (if playing then "❚❚ Pause" else "▶ Play") ]
      , stepButton "step-forward" "Next event" "▶" (Step 1)
      , stepButton "step-last" "Last event" "⏭" StepToEnd
      ]
  ]
  where
  total = entryCount shown.run
  moment = momentAt shown.run state.cursor
  playing = isJust state.playing
  stepButton id title glyph action =
    HH.button [ HP.id id, cls "ge-button ge-button--quiet st-step", HP.title title, HP.attr (HH.AttrName "aria-label") title, HE.onClick \_ -> action ] [ HH.text glyph ]

scrubber :: forall m. State -> Shown -> H.ComponentHTML Action () m
scrubber state shown =
  HH.input
    [ HP.type_ HP.InputRange
    , HP.id "scrubber"
    , cls "ge-scrubber"
    , HP.min 0.0
    , HP.max (toNumber (entryCount shown.run - 1))
    , HP.step (HP.Step 1.0)
    , HP.value (show state.cursor)
    , HP.attr (HH.AttrName "aria-label") "Event"
    , HE.onValueInput \raw -> SetCursor (fromMaybe state.cursor (Int.fromString raw))
    ]

-- | The run, as one line: "Line 9 out · load factor 0.70 · shedding off ·
-- | default settings".
titleOf :: Scenario -> String
titleOf scenario =
  joinWith " · "
    [ (if Array.length scenario.forcedOut == 1 then "Line " else "Lines ") <> joinWith " and " (map (show <<< unwrap) scenario.forcedOut) <> " out"
    , "load factor " <> showLoadFactor scenario.loadFactor
    , "shedding " <> (if scenario.shedding then "on" else "off")
    , case scenario.preset of
        Defaults -> "default settings"
        preset -> String.toLower (presetTitle preset)
    ]

showLoadFactor :: LoadFactor -> String
showLoadFactor (LoadFactor lf) = toStringWith (fixed 2) lf

renderControls :: forall m. State -> H.ComponentHTML Action () m
renderControls state =
  HH.section [ cls "st-controls", HP.attr (HH.AttrName "aria-label") "The run" ]
    [ HH.label [ cls "st-control" ]
        [ HH.span [ cls "st-control-name" ] [ HH.text "Line out first" ]
        , HH.select [ HP.id "outage", HE.onValueChange ChooseOutage ]
            ( map
                ( \b ->
                    HH.option
                      [ HP.value (show (unwrap b.id)), HP.selected (state.scenario.forcedOut == [ b.id ]) ]
                      [ HH.text ("Line " <> show (unwrap b.id) <> " (bus " <> show (unwrap b.fromBus) <> "–" <> show (unwrap b.toBus) <> ")") ]
                )
                branches
                <> (if Array.length state.scenario.forcedOut == 1 then [] else [ HH.option [ HP.value "", HP.selected true, HP.disabled true ] [ HH.text ("Lines " <> joinWith ", " (map (show <<< unwrap) state.scenario.forcedOut)) ] ])
            )
        ]
    , choiceGroup "Load factor" "load-factor"
        (map (\lf -> { id: "lf-" <> loadFactorName lf, label: showLoadFactor lf, on: lf == state.scenario.loadFactor, action: ChooseLoadFactor lf, data: loadFactorName lf }) stepperLoadFactors)
    , choiceGroup "Under-voltage shedding" "shedding"
        [ { id: "shedding-off", label: "off", on: not state.scenario.shedding, action: ChooseShedding false, data: "off" }
        , { id: "shedding-on", label: "on", on: state.scenario.shedding, action: ChooseShedding true, data: "on" }
        ]
    , choiceGroup "Relay settings" "preset"
        (map (\p -> { id: "preset-" <> presetName p, label: presetTitle p, on: p == state.scenario.preset, action: ChoosePreset p, data: presetName p }) presets)
    , if state.scenario == opening then HH.text ""
      else HH.button [ HP.id "back-to-opening", cls "ge-button ge-button--quiet st-back", HE.onClick \_ -> BackToOpening ] [ HH.text "Back to the opening run" ]
    ]
  where
  branches = case state.showing of
    Shows shown -> shown.network.branches
    _ -> []
  choiceGroup name key choices =
    HH.div [ cls "st-control", HP.attr (HH.AttrName "role") "group", HP.attr (HH.AttrName "aria-label") name ]
      [ HH.span [ cls "st-control-name" ] [ HH.text name ]
      , HH.div [ cls "ge-switch st-choices" ]
          ( map
              ( \c ->
                  HH.button
                    [ HP.id c.id
                    , cls (if c.on then "ge-switch-option ge-switch-option--on" else "ge-switch-option")
                    , HP.attr (HH.AttrName ("data-" <> key)) c.data
                    , HP.attr (HH.AttrName "aria-pressed") (if c.on then "true" else "false")
                    , HE.onClick \_ -> c.action
                    ]
                    [ HH.text c.label ]
              )
              choices
          )
      ]

renderNotRecorded :: forall m. Replay -> String -> H.ComponentHTML Action () m
renderNotRecorded replay why =
  HH.section [ cls "st-absent", HP.id "not-recorded" ]
    [ HH.h2 [ cls "st-absent-title" ] [ HH.text "This state was not recorded" ]
    , HH.p [ HP.id "not-recorded-why" ] [ HH.text why ]
    , HH.p_
        [ HH.text ("The replay answers only from " <> possessive (replaySolver replay) <> " recorded power flows; this one needs the real solver, which is the demo. Run it in the demo's ")
        , HH.a [ HP.href (replayLab replay) ] [ HH.text "Lab" ]
        , HH.text ", on your own machine once "
        , HH.a [ HP.href labInstallUrl ] [ HH.text "Grid Explorer is installed" ]
        , HH.text (" (" <> replayRun replay <> "), or go ")
        , HH.button [ HP.id "back-to-opening-absent", cls "ge-button ge-button--quiet", HE.onClick \_ -> BackToOpening ] [ HH.text "back to the opening run" ]
        , HH.text "."
        ]
    ]

-- | The replay, one thing at a time: the transport bar (sticky: the time,
-- | the steps, the scrubber and one line on what just happened), then the
-- | network at this event and every event (the lanes, and the list with the
-- | current event opened out), with the machine of the current event's
-- | device kept beside them.
renderShown :: forall m. State -> Shown -> H.ComponentHTML Action () m
renderShown state shown =
  HH.div [ cls "st-replay" ]
    [ HH.div [ cls "st-stage" ]
        [ HH.div [ cls "st-main" ] [ figure, everyEvent ]
        , HH.div [ cls "st-side" ] [ machine ]
        ]
    ]
  where
  figure =
    HH.section [ cls "st-figure", HP.id "network", HP.attr (HH.AttrName "aria-labelledby") "now-headline" ]
        [ HH.h2 [ cls "st-now-headline", HP.id "now-headline", HP.attr (HH.AttrName "aria-live") "polite" ] [ HH.text story.headline ]
        , HH.div
            [ HP.id "diagram"
            , cls "ge-diagram-box st-diagram-box"
            , HE.onMouseOver (DiagramPointer <<< MouseEvent.toEvent)
            , HE.onMouseLeave (const DiagramLeave)
            , HE.onClick (DiagramClick <<< MouseEvent.toEvent)
            ]
            []
        , HH.p [ HP.id "moment-totals", cls "st-totals" ]
            [ HH.text case moment.frame of
                Just frame -> megawatts frame.servedMw <> " served · " <> megawatts frame.shedMw <> " shed · " <> megawatts frame.lostMw <> " lost"
                Nothing -> "No power flow yet"
            ]
        , HH.p [ cls "ge-note st-figure-note" ]
            [ HH.text "Click a line to take it out first instead. Numbers are pandapower's, from 0: MATPOWER's bus n is bus n − 1 here." ]
        , HH.details [ cls "st-more", HP.id "diagram-key" ]
            [ HH.summary_ [ HH.text "Key" ]
            , HH.div [ HP.id "legend", cls "ge-legend-box" ]
                [ HH.div [ HP.id "legend-loading" ] []
                , HH.div [ HP.id "legend-lines" ] []
                , HH.div [ HP.id "legend-voltage" ] []
                , HH.div [ HP.id "legend-limits" ] []
                , HH.div [ HP.id "legend-symbols" ] []
                ]
            ]
        ]
  everyEvent =
    HH.section [ cls "st-every", HP.id "every-event", HP.attr (HH.AttrName "aria-labelledby") "every-title" ]
        [ HH.h2 [ cls "ge-block-title", HP.id "every-title" ] [ HH.text "Every event" ]
        , HH.div [ HP.id "lanes", cls "st-lanes-box", HE.onClick (LanesClick <<< MouseEvent.toEvent) ] []
        , HH.p [ cls "ge-note st-lanes-key" ]
            [ HH.text "A lane per relay that moves. A thin rule: resting in its first state; light: waiting on a deadline; dark: final. A tick is a move; the ring is the move on the cursor; what is still to come is pale. Click a lane to keep its machine in view; click again to follow the events." ]
        , HH.ol [ HP.id "events", cls "ge-events st-events-list" ] (mapWithIndex eventRow shown.run.answer.timeline.entries)
        ]
  machine =
    HH.section [ cls "st-machine", HP.attr (HH.AttrName "aria-label") "The device's state machine" ]
        ( case subject of
            Nothing -> [ HH.p [ cls "ge-quiet" ] [ HH.text "No device has moved yet." ] ]
            Just device ->
              [ HH.h2 [ cls "ge-block-title", HP.id "machine-title" ] [ HH.text (deviceName device) ]
              , HH.p [ cls "ge-quiet st-machine-mode", HP.id "machine-mode" ]
                  [ HH.text
                      ( maybe "" (\spec -> spec.title <> ". ") (machineFor shown.run device)
                          <> if isJust state.pinned then "Kept: click its lane again to follow the events." else "The device of the current event."
                      )
                  ]
              , HH.div [ HP.id "machine", cls "st-machine-box" ] []
              , HH.p [ cls "st-machine-now", HP.id "machine-now" ] [ HH.text (machineNowText shown device moment) ]
              , HH.details [ cls "st-more", HP.id "machine-more", HE.handler (EventType "toggle") (const Resized) ]
                  [ HH.summary_ [ HH.text "Key, and how it is drawn" ]
                  , HH.div [ HP.id "machine-key", cls "st-machine-key" ] []
                  , HH.p [ cls "ge-note", HP.id "machine-caption" ]
                      [ HH.text "Drawn from the artifact: every transition Glassbox finds by resolving each state and event under the device's settings, laid out as the tree a run follows from its first state. An edge is named by its events' ids, as the machine's rules name them; one name serves an edge and its reverse, or the edges a deadline can take from one state. The disturbance's edges are not named: it can strike from any state." ]
                  ]
              ]
        )
  total = entryCount shown.run
  moment = momentAt shown.run state.cursor
  story = storyAt (replaySolver state.replay) shown.run moment
  subject = subjectDevice state shown
  -- The current event's row is opened out: what "This event" said, the
  -- reasons under the headline; at the last event, how the run ends.
  eventRow index entry =
    HH.li
      ( [ cls ("ge-event" <> (if index == state.cursor then " is-current" else "") <> (if index > state.cursor then " is-future" else ""))
        , HP.attr (HH.AttrName "data-entry") (show index)
        , HE.onClick \_ -> SetCursor index
        ]
          <> (if index == state.cursor then [ HP.attr (HH.AttrName "aria-current") "step" ] else [])
      )
      ( [ HH.span [ cls "ge-event-time" ] [ HH.text (formatTime (entryTime entry)) ]
        , HH.span [ cls "ge-event-text" ] [ HH.text (describeEntry shown.run entry) ]
        ]
          <>
            if index /= state.cursor then []
            else
              [ HH.ul [ HP.id "now-reasons", cls "st-now-reasons" ]
                  ( map (\r -> HH.li_ [ HH.text r ]) story.reasons
                      <> (if index == total - 1 then [ HH.li [ HP.id "termination", cls "st-ending" ] [ HH.text (endingText shown.run.answer.timeline) ] ] else [])
                  )
              ]
      )

-- | The device the machine view shows: the kept one, or the current
-- | event's, or the first to move.
subjectDevice :: State -> Shown -> Maybe DeviceLayout
subjectDevice state shown = find (\d -> Just d.id == chosen) shown.run.answer.devices
  where
  chosen = state.pinned <|> subjectAt shown.run state.cursor <|> map _.device.id (Array.head shown.lanes)

machineNowText :: Shown -> DeviceLayout -> Moment -> String
machineNowText shown device moment = case find (\d -> d.device.id == device.id) moment.devices, machineFor shown.run device of
  Just now, Just spec ->
    "In " <> shortLabel now.stateLabel <> " since " <> formatTime now.since <> "."
      <> case now.timer of
        Just timer -> " Waiting: " <> timer.toCome <> " at " <> formatTime timer.dueAt <> "."
        Nothing
          | isFinal spec now.state -> " Final."
          | otherwise -> ""
  _, _ -> ""
  where
  isFinal spec id = maybe false _.final (find (\s -> s.id == id) spec.states)

-- =============================================================================
-- Actions
-- =============================================================================

handleAction :: forall o m. MonadAff m => Action -> H.HalogenM State Action () o m Unit
handleAction = case _ of
  Initialize -> do
    w <- liftEffect window
    void $ H.subscribe $ eventListener (EventType "keydown") (Window.toEventTarget w) (KeyboardEvent.fromEvent >=> (Just <<< KeyPressed))
    void $ H.subscribe $ eventListener (EventType "resize") (Window.toEventTarget w) (const (Just Resized))
    void $ H.subscribe $ eventListener (EventType "hashchange") (Window.toEventTarget w) (const (Just HashChanged))
    fragment <- liftEffect (location w >>= hash)
    let scenario = fromMaybe opening (scenarioFromFragment fragment)
    H.modify_ _ { scenario = scenario }
    -- The opening panel, on a cold visit only: not when the address names a
    -- run or a part of the page (a shared link goes straight to it), and
    -- not once it has been dismissed in this browser.
    seen <- liftEffect introSeen
    when (Array.elem fragment [ "", "#" ] && not seen) openPanel
    liftAff fetchMachines >>= case _ of
      Left why -> do
        replay <- H.gets _.replay
        H.modify_ _ { showing = Broken ("The relays' machine files did not load: " <> why <> replayAbsent replay) }
      Right machines -> do
        H.modify_ _ { machines = Just machines }
        showScenario scenario

  KeyPressed event -> do
    panel <- H.gets _.panel
    elsewhere <- liftEffect (keysBelongElsewhere (KeyboardEvent.toEvent event))
    unless (panel || elsewhere) case KeyboardEvent.key event of
      "ArrowRight" -> prevent event *> handleAction (Step 1)
      "ArrowLeft" -> prevent event *> handleAction (Step (-1))
      "Home" -> prevent event *> handleAction (SetCursor 0)
      "End" -> prevent event *> handleAction StepToEnd
      " " -> prevent event *> handleAction TogglePlay
      _ -> pure unit

  ChooseOutage raw -> for_ (Int.fromString raw) \branch -> change _ { forcedOut = [ BranchId branch ] }
  ChooseLoadFactor lf -> change _ { loadFactor = lf }
  ChooseShedding on -> change _ { shedding = on }
  ChoosePreset preset -> change _ { preset = preset }
  BackToOpening -> change (const opening)

  SetCursor index -> moveCursor (const index)
  Step delta -> moveCursor (_ + delta)
  StepToEnd -> moveCursor (const top)

  TogglePlay -> do
    state <- H.get
    case state.playing of
      Just fork -> do
        H.kill fork
        H.modify_ _ { playing = Nothing }
      Nothing -> do
        -- From the end, play starts again from the beginning.
        atEnd <- H.gets \s -> case s.showing of
          Shows shown -> s.cursor >= entryCount shown.run - 1
          _ -> true
        when atEnd (moveCursor (const 0))
        fork <- H.fork playLoop
        H.modify_ _ { playing = Just fork }

  Advance -> do
    state <- H.get
    case state.showing of
      Shows shown | state.cursor < entryCount shown.run - 1 -> moveCursor (_ + 1)
      _ -> stopPlaying

  LanesClick event -> do
    entry <- liftEffect (attributeUnder "[data-entry]" "data-entry" event)
    device <- liftEffect (attributeUnder "[data-device]" "data-device" event)
    case entry >>= Int.fromString of
      Just index -> moveCursor (const index)
      Nothing -> for_ device \id -> do
        H.modify_ \s -> s { pinned = if s.pinned == Just (Devices.DeviceId id) then Nothing else Just (Devices.DeviceId id) }
        redraw

  DiagramPointer event -> do
    target <- liftEffect (markUnder event)
    hovered <- H.gets _.hovered
    when (hovered /= target) do
      H.modify_ _ { hovered = target }
      redraw

  DiagramLeave -> do
    hovered <- H.gets _.hovered
    when (isJust hovered) do
      H.modify_ _ { hovered = Nothing }
      redraw

  DiagramClick event -> do
    target <- liftEffect (markUnder event)
    case target of
      Just (FocusBranch branch) -> change _ { forcedOut = [ branch ] }
      _ -> pure unit

  Resized -> redraw

  OpenPanel -> openPanel

  ClosePanel -> withPanel (Dialog.close Nothing)

  -- However it closed (the ×, Escape, a click outside, Start), it is not
  -- shown again on its own in this browser.
  PanelClosed -> do
    H.modify_ _ { panel = false }
    liftEffect markIntroSeen

  PanelClick event -> do
    -- The dialog's body fills it, so a click whose target is the dialog
    -- itself landed on the backdrop, outside the panel.
    onBackdrop <- liftEffect case Event.target event >>= Element.fromEventTarget of
      Just element -> (_ == "about-panel") <$> Element.id element
      Nothing -> pure false
    when onBackdrop (withPanel (Dialog.close Nothing))

  -- From the keyboard, the focus goes to the next-event button, ringed, so
  -- Enter steps. From a mouse (a click has a click count, `detail`), to the
  -- bar itself, which draws no ring: the steps are in plain view, and Tab
  -- reaches them first.
  StartReplay event -> do
    withPanel (Dialog.close Nothing)
    let pointer = UIEvent.detail (MouseEvent.toUIEvent event) > 0
    liftEffect (focusOn (if pointer then "#transport" else "#step-forward"))

  ToggleChooser -> H.modify_ \s -> s { choosing = not s.choosing }

  -- A link within the page (the badge's "How this works", #how's "Back to
  -- the replay") moves the fragment off the run. Put the run back without
  -- moving the page, so a reload still opens on it; a fragment that names
  -- another run is followed.
  HashChanged -> do
    fragment <- liftEffect (window >>= location >>= hash)
    current <- H.gets _.scenario
    case scenarioFromFragment fragment of
      Just scenario | scenario /= current -> change (const scenario)
      Just _ -> pure unit
      Nothing -> liftEffect (writeFragment current)

  where
  openPanel = do
    H.modify_ _ { panel = true }
    withPanel \dialog -> do
      already <- Dialog.open dialog
      unless already (Dialog.showModal dialog)

  withPanel :: (HTMLDialogElement -> Effect Unit) -> H.HalogenM State Action () o m Unit
  withPanel f = H.getHTMLElementRef panelRef >>= traverse_ \element -> for_ (Dialog.fromHTMLElement element) (liftEffect <<< f)

  top = 1000000
  prevent event = liftEffect (Event.preventDefault (KeyboardEvent.toEvent event))

  change :: (Scenario -> Scenario) -> H.HalogenM State Action () o m Unit
  change f = do
    stopPlaying
    scenario <- H.gets (f <<< _.scenario)
    H.modify_ _ { scenario = scenario, pinned = Nothing, cursor = 0, hovered = Nothing, choosing = false }
    liftEffect (writeFragment scenario)
    showScenario scenario

  moveCursor change' = do
    state <- H.get
    case state.showing of
      Shows shown -> do
        let index = max 0 (min (entryCount shown.run - 1) (change' state.cursor))
        when (index /= state.cursor) do
          H.modify_ _ { cursor = index }
          redraw
      _ -> pure unit

  playLoop = do
    liftAff (delay (Milliseconds 900.0))
    handleAction Advance
    playing <- H.gets _.playing
    when (isJust playing) playLoop

  stopPlaying = do
    playing <- H.gets _.playing
    for_ playing \fork -> H.kill fork
    H.modify_ _ { playing = Nothing }

-- | Show a scenario: load its load factor's recording if it is not loaded,
-- | run it, and draw it.
showScenario :: forall o m. MonadAff m => Scenario -> H.HalogenM State Action () o m Unit
showScenario scenario = do
  state <- H.get
  case state.machines of
    Nothing -> pure unit
    Just machines -> case Array.elem scenario.loadFactor stepperLoadFactors of
      false -> H.modify_ _ { showing = NotRecorded ("Load factor " <> showLoadFactor scenario.loadFactor <> " was not recorded; the recorded ones are " <> joinWith ", " (map showLoadFactor stepperLoadFactors) <> ".") }
      true -> do
        let name = loadFactorName scenario.loadFactor
        recording <- case Map.lookup name state.recordings of
          Just loaded -> pure (Right loaded)
          Nothing -> do
            H.modify_ _ { showing = Waiting ("Loading the power flows recorded at load factor " <> showLoadFactor scenario.loadFactor) }
            loaded <- liftAff (fetchRecording scenario.loadFactor)
            for_ loaded \r -> H.modify_ \s -> s { recordings = Map.insert name r s.recordings }
            pure loaded
        -- The scenario may have changed while the file was loading.
        current <- H.gets _.scenario
        when (current == scenario) do
          H.modify_ _ { showing = shownFor machines scenario recording }
          redraw
          -- The panel's "Loading the replay…" has become Start: take the
          -- focus there, so Enter starts.
          panel <- H.gets _.panel
          when panel (liftEffect (focusOn "#about-start"))

shownFor :: Machines -> Scenario -> Either String Recording -> Showing
shownFor machines scenario = case _ of
  Left why -> Broken ("The recorded power flows did not load: " <> why)
  Right recording -> case networkFrom recording of
    Left failure -> NotRecorded (unrecordedText failure)
    Right network -> case runFrom machines recording scenario of
      Unrecorded failure -> NotRecorded (unrecordedText failure)
      Unrunnable problems -> Broken (joinWith "; " (map describeProblem problems))
      Ran report ->
        let
          run = runOf (requestOf scenario) report
          final = case report.timeline.final.time of
            Devices.Milliseconds t -> t
          until = final + max 1000 (final / 8)
        in
          Shows
            { run
            , network
            , lanes: lanesOf run until
            , until
            , machineViews: machineViewsOf run
            }

requestOf :: Scenario -> ProtectionRequest
requestOf scenario =
  { forcedOut: scenario.forcedOut
  , loadFactor: Just scenario.loadFactor
  , underVoltage: Just scenario.shedding
  , settings: case presetSettings scenario.preset of
      [] -> Nothing
      settings -> Just settings
  }

-- | Each machine as the run's devices are configured, laid out once per
-- | distinct configuration.
machineViewsOf :: Run -> Array MachineView
machineViewsOf run = Array.nubByEq (\a b -> a.key == b.key) (mapMaybe view run.answer.devices)
  where
  view device = do
    spec <- machineFor run device
    let set = configured (map (\s -> Tuple s.config s.value) device.settings) spec
    pure { key: viewKey device, spec: set }

viewKey :: DeviceLayout -> String
viewKey device = unwrap device.machine <> " " <> joinWith ";" (map (\s -> configText s.config <> "=" <> valueText s.value) device.settings)
  where
  configText (ConfigId c) = c
  valueText = case _ of
    VNumber n -> show n
    VBoolean b -> show b
    VString t -> t

-- | Why a state is not in the recording, in words.
unrecordedText :: ReplayFailure -> String
unrecordedText = case _ of
  Transcript.NotRecorded asked -> case asked.operation of
    "flows" -> "The run asks for a power flow" <> outText asked.request <> " that was not recorded."
    operation -> "The run asks the solver for a " <> operation <> " that was not recorded."
  Transcript.AnswerUndecodable bad -> "The recording is damaged: " <> bad.operation <> ": " <> bad.why
  where
  outText :: Json -> String
  outText request = case hush (CA.decode solveSpecCodec request) of
    Nothing -> ""
    Just spec ->
      let
        out = map (\e -> show e.index) spec.branchesOut
        shed = nubbed (map (\l -> show (unwrap l.bus)) (filter (not <<< _.inService) spec.loads))
      in
        (if null out then " with nothing out" else " with line " <> joinWith ", " out <> " out")
          <> (if null shed then "" else " and bus " <> joinWith ", " shed <> " shed")
  nubbed = Array.nub

-- =============================================================================
-- Drawing
-- =============================================================================

redraw :: forall o m. MonadAff m => H.HalogenM State Action () o m Unit
redraw = do
  state <- H.get
  case state.showing of
    Shows shown -> do
      machineWidth <- liftEffect (boxWidth "#machine")
      -- A machine is laid out once for each width its box has had.
      let
        view = subjectDevice state shown >>= \device -> find (\v -> v.key == viewKey device) shown.machineViews
        cacheKey = maybe "" (\v -> v.key <> " @" <> show machineWidth) view
        laid = case Map.lookup cacheKey state.laidOut of
          Just known -> Just known
          Nothing -> view >>= \v -> fittedLayout machineWidth machineLayouts v.spec
      for_ laid \l -> unless (Map.member cacheKey state.laidOut) (H.modify_ \s -> s { laidOut = Map.insert cacheKey l s.laidOut })
      liftEffect (drawShown state shown laid)
    _ -> pure unit

drawShown :: State -> Shown -> Maybe Laid -> Effect Unit
drawShown state shown laid = do
      let
        moment = momentAt shown.run state.cursor
        subject = subjectDevice state shown
      width <- boxWidth "#lanes"
      void $ rerender "#lanes" (lanesTree { run: shown.run, lanes: shown.lanes, until: shown.until, moment, selected: map _.id subject, width: max 280.0 width })
      void $ rerender "#diagram" (diagramTree "Single-line diagram of case30 at this event" (protectionScene { network: shown.network, run: shown.run, moment, focus: state.hovered }))
      let parts = legendTrees ProtectionLegend (shedPickup shown)
      void $ rerender "#legend-loading" parts.loading
      void $ rerender "#legend-lines" parts.lines
      void $ rerender "#legend-voltage" parts.voltage
      void $ rerender "#legend-limits" parts.limits
      void $ rerender "#legend-symbols" parts.symbols
      for_ subject \device ->
        for_ (find (\v -> v.key == viewKey device) shown.machineViews) \view ->
          for_ laid \l -> do
            void $ rerender "#machine" (machineTree quietStyle view.spec (highlightFor shown moment device view.spec) l)
            keepCurrentInView
      keyWidth <- boxWidth "#machine-key"
      when (keyWidth > 0.0) do
        void $ rerender "#machine-key" (machineKey defaultStyle 13.0 keyWidth)

-- | The machine beside the network supports it and must not compete: the
-- | package's own style, its greys a step lighter, so only the state the
-- | device is in and the move it just made stay in full ink.
quietStyle :: Style
quietStyle = defaultStyle { muted = "#7b818b", faint = "#b3b8bf" }

-- | The machine drawing's layout: top to bottom, at 14 px for state names
-- | and 12 px for edge labels, the smallest the page allows. It is the one
-- | that fits the machine's column (432 px; the overcurrent relay is 423 px
-- | wide this way), so it is the only one tried: laying out a wider one
-- | first, to see that it does not fit, was a third of the time the page
-- | took to open. Drawn at its own size; where a one-column window is
-- | narrower than the drawing (a phone), its box scrolls sideways.
machineLayouts :: Array LayoutOptions
machineLayouts =
  [ defaultLayoutOptions { direction = TopToBottom, stateText = shortLabel, stateFontSize = 14.0, edgeFontSize = 12.0, statePaddingX = 10.0, layerGap = 64.0, siblingGap = 24.0, backEdgeBow = 0.25 }
  ]

-- | What the run says about a device's machine at the cursor: its state, the
-- | last move it made, and the deadline it is waiting on.
highlightFor :: Shown -> Moment -> DeviceLayout -> Spec -> Highlight
highlightFor shown moment device spec =
  { current: map _.state now
  , taken: lastMove <#> \m -> { from: m.from, to: m.to, deadline: maybe false (\d -> d.fires == m.event) (deadlineFor spec m.from) }
  , pending: now >>= _.timer <#> \timer -> "due " <> formatTime timer.dueAt
  }
  where
  now = find (\d -> d.device.id == device.id) moment.devices
  lastMove = Array.last (mapMaybe own (Array.slice 0 (moment.cursor + 1) shown.run.answer.timeline.entries))
  own = case _ of
    Devices.DeviceMoved r | r.device == device.id -> Just r
    _ -> Nothing

-- | The shedding relay's pick-up in per unit, from the run's devices.
shedPickup :: Shown -> Maybe Number
shedPickup shown = do
  spec <- find (\s -> machineIdOf s == underVoltageShedding) shown.run.answer.machines
  let world = case find (\d -> d.machine == underVoltageShedding) shown.run.answer.devices of
        Just device -> configuredWorld spec device
        Nothing -> configuredWorld spec { id: Devices.DeviceId "", machine: underVoltageShedding, attachment: OnBus (BusId 0), settings: [] }
  case Map.lookup (ConfigId "pickup-percent") world.config of
    Just (VNumber n) -> Just (n / 100.0)
    _ -> Nothing

-- =============================================================================
-- The fragment
-- =============================================================================

scenarioFromFragment :: String -> Maybe Scenario
scenarioFromFragment fragment = do
  body <- stripPrefix (Pattern "#") fragment
  let
    pairs = mapMaybe pair (split (Pattern "&") body)
    pair p = case split (Pattern "=") p of
      [ k, v ] -> Just (Tuple k v)
      _ -> Nothing
    find' k = map (\(Tuple _ v) -> v) (find (\(Tuple key _) -> key == k) pairs)
  out <- find' "out" >>= \raw -> traverse Int.fromString (split (Pattern ",") raw)
  when (null out) Nothing
  pure
    { forcedOut: map BranchId out
    , loadFactor: fromMaybe opening.loadFactor (find' "lf" >>= \name -> loadFactorFromName name <|> hundredths name)
    , shedding: find' "shedding" == Just "on"
    , preset: fromMaybe Defaults (find' "preset" >>= presetFromName)
    }
  where
  hundredths name = Int.fromString name <#> \n -> LoadFactor (toNumber n / 100.0)

writeFragment :: Scenario -> Effect Unit
writeFragment scenario = do
  w <- window
  h <- history w
  replaceState (unsafeToForeign unit) (DocumentTitle "") (URL ("#" <> scenarioKey scenario)) h

-- =============================================================================
-- Small things
-- =============================================================================

markUnder :: Event -> Effect (Maybe Focus)
markUnder event = do
  branch <- attributeUnder "[data-branch]" "data-branch" event
  bus <- attributeUnder "[data-bus]" "data-bus" event
  pure $ map (FocusBranch <<< BranchId) (branch >>= Int.fromString)
    <|> map (FocusBus <<< BusId) (bus >>= Int.fromString)

-- | Where the machine drawing is wider than its box (a phone), scroll the
-- | box so that the state the machine is in is in the middle of it.
keepCurrentInView :: Effect Unit
keepCurrentInView = do
  w <- window
  d <- document w
  let parent = HTMLDocument.toParentNode d
  box <- querySelector (QuerySelector "#machine") parent
  current <- querySelector (QuerySelector "#machine [data-current] rect") parent
  for_ box \b -> for_ current \c -> do
    outer <- Element.getBoundingClientRect b
    inner <- Element.getBoundingClientRect c
    left <- Element.scrollLeft b
    let
      centre = left + (inner.left - outer.left) + inner.width / 2.0
      visible = inner.left >= outer.left && inner.right <= outer.right
    unless visible do
      Element.setScrollLeft (max 0.0 (centre - outer.width / 2.0)) b

-- | The width of an element on the page, in CSS pixels.
boxWidth :: String -> Effect Number
boxWidth selector = do
  w <- window
  d <- document w
  found <- querySelector (QuerySelector selector) (HTMLDocument.toParentNode d)
  case found of
    Nothing -> pure 0.0
    Just element -> _.width <$> Element.getBoundingClientRect element

attributeUnder :: String -> String -> Event -> Effect (Maybe String)
attributeUnder selector name event = case Event.target event >>= Element.fromEventTarget of
  Nothing -> pure Nothing
  Just element -> Element.closest (QuerySelector selector) element >>= case _ of
    Nothing -> pure Nothing
    Just found -> Element.getAttribute name found

-- | Whether the page's keys (arrows, Home, End, space) should be left to
-- | the browser. They step the replay unless the key is pressed in a field
-- | (a select, a slider), or in the section on how the replay works, or
-- | while that section is being read: its top edge is above the middle of
-- | the window. Then Home, End and space scroll, as on any page.
keysBelongElsewhere :: Event -> Effect Boolean
keysBelongElsewhere event = do
  typing <- isTyping event
  w <- window
  d <- document w
  how <- querySelector (QuerySelector "#how") (HTMLDocument.toParentNode d)
  case how of
    Nothing -> pure typing
    Just section -> do
      inside <- case Event.target event >>= Node.fromEventTarget of
        Just node -> Node.contains (Element.toNode section) node
        Nothing -> pure false
      top <- _.top <$> Element.getBoundingClientRect section
      height <- Window.innerHeight w
      pure (typing || inside || top < toNumber height / 2.0)

-- | The opening panel has been dismissed in this browser. Storage may be
-- | missing or refuse (a private window, blocked site data): then the panel
-- | is shown again next time, and nothing else changes.
introSeen :: Effect Boolean
introSeen = either (const false) (_ == Just "dismissed") <$> try (window >>= Window.localStorage >>= Storage.getItem introKey)

markIntroSeen :: Effect Unit
markIntroSeen = void (try (window >>= Window.localStorage >>= Storage.setItem introKey "dismissed"))

introKey :: String
introKey = "grid-explorer.relays.opening-panel"

focusOn :: String -> Effect Unit
focusOn selector = do
  d <- window >>= document
  found <- querySelector (QuerySelector selector) (HTMLDocument.toParentNode d)
  for_ (found >>= HTMLElement.fromElement) HTMLElement.focus

-- | Whether a key press belongs to a field (a select, a slider) rather than
-- | to the page.
isTyping :: Event -> Effect Boolean
isTyping event = case Event.target event >>= HTMLElement.fromEventTarget of
  Nothing -> pure false
  Just element -> pure (Array.elem (String.toUpper (Element.tagName (HTMLElement.toElement element))) [ "INPUT", "SELECT", "TEXTAREA" ])

megawatts :: Number -> String
megawatts mw = toStringWith (fixed 2) mw <> " MW"

