-- | The Grid Explorer page: the network, the load-factor knob, N-1 and the
-- | cascade.
module GE.Component.App where

import Prelude

import Data.Array (elem, filter, length, snoc)
import Data.Either (Either(..))
import Data.Maybe (Maybe(..), isJust)
import Data.Number (fromString)
import Data.Number.Format (fixed, toStringWith)
import Effect.Aff.Class (class MonadAff, liftAff)
import Effect.Class (liftEffect)
import GE.Data.Loader as Loader
import GE.Types (AppPhase(..))
import GE.Viz.CascadeTimeline as CascadeTimeline
import GE.Viz.NetworkGraph as NetworkGraph
import Data.Newtype (unwrap)
import Grid.Api (CascadeReport, ContingencyReport)
import Grid.Types (BranchId(..), LoadFactor(..), NetworkState)
import Halogen as H
import Halogen.HTML as HH
import Halogen.HTML.Events as HE
import Halogen.HTML.Properties as HP
import Halogen.Subscription as HS

type State =
  { phase :: AppPhase
  , loadFactor :: LoadFactor
  , network :: Maybe NetworkState
  , contingency :: Maybe ContingencyReport
  , cascade :: Maybe CascadeReport
  , selectedLines :: Array BranchId
  , statusMessage :: String
  }

data Action
  = Initialize
  | SetLoadFactor String
  | RunContingency
  | SimulateCascade
  | LineClicked BranchId
  | ClearSelection

-- | The operating point the page opens at. The API's own default is the same
-- | figure; the page always sends its own, so the two cannot disagree.
initialLoadFactor :: LoadFactor
initialLoadFactor = LoadFactor 0.7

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
  , loadFactor: initialLoadFactor
  , network: Nothing
  , contingency: Nothing
  , cascade: Nothing
  , selectedLines: []
  , statusMessage: "Loading..."
  }

render :: forall m. State -> H.ComponentHTML Action () m
render state = case state.phase of
  Loading ->
    HH.div [ HP.class_ (H.ClassName "app loading") ]
      [ HH.div [ HP.class_ (H.ClassName "spinner") ] []
      , HH.p_ [ HH.text "Loading power grid data..." ]
      ]

  Error msg ->
    HH.div [ HP.class_ (H.ClassName "app error") ]
      [ HH.h2_ [ HH.text "Error" ]
      , HH.p [ HP.id "error-message" ] [ HH.text msg ]
      , HH.p_ [ HH.text "The page needs the Grid Explorer API behind /api." ]
      ]

  Ready ->
    HH.div [ HP.class_ (H.ClassName "app ready") ]
      [ renderHeader
      , renderControls state
      , HH.div [ HP.class_ (H.ClassName "main-content") ]
          [ HH.div [ HP.class_ (H.ClassName "panel network-panel") ]
              [ HH.h3_ [ HH.text "Network Topology" ]
              , HH.p [ HP.class_ (H.ClassName "panel-hint") ]
                  [ HH.text "Click lines to take them out, then simulate the cascade. A toy model: lines trip at once at 100 % of rating, generation is scaled with load but never redispatched after a trip, and an island with no slack bus is shed whole." ]
              , HH.div [ HP.id "network-container" ] []
              ]
          , renderInfoPanel state
          ]
      , HH.div [ HP.class_ (H.ClassName "panel cascade-panel") ]
          [ HH.h3_ [ HH.text "Cascade Timeline" ]
          , HH.div [ HP.id "cascade-container" ] []
          ]
      ]

renderHeader :: forall m. H.ComponentHTML Action () m
renderHeader =
  HH.header_
    [ HH.h1_ [ HH.text "Grid Explorer" ]
    , HH.p [ HP.class_ (H.ClassName "subtitle") ]
        [ HH.text "IEEE 30-bus network: power flow, N-1 and cascading failure" ]
    , HH.div [ HP.class_ (H.ClassName "tech-badges") ]
        [ badge "PureScript analysis"
        , badge "compiled to Python by Pythia"
        , badge "pandapower power flow"
        , badge "Halogen page"
        ]
    ]
  where
  badge label = HH.span [ HP.class_ (H.ClassName "badge") ] [ HH.text label ]

renderControls :: forall m. State -> H.ComponentHTML Action () m
renderControls state =
  HH.div [ HP.class_ (H.ClassName "controls") ]
    [ HH.label [ HP.class_ (H.ClassName "load-factor") ]
        [ HH.text "Load factor "
        , HH.input
            [ HP.type_ HP.InputRange
            , HP.id "load-factor"
            , HP.min 0.5
            , HP.max 1.2
            , HP.step (HP.Step 0.05)
            , HP.value (decimals 2 (unwrap state.loadFactor))
            , HE.onValueChange SetLoadFactor
            ]
        , HH.span [ HP.id "load-factor-value" ] [ HH.text (decimals 2 (unwrap state.loadFactor)) ]
        ]
    , HH.div [ HP.class_ (H.ClassName "control-group") ]
        [ HH.button
            [ HP.class_ (H.ClassName "btn")
            , HP.id "run-contingency"
            , HE.onClick \_ -> RunContingency
            ]
            [ HH.text "N-1 Analysis" ]
        , HH.button
            [ HP.class_ (H.ClassName "btn btn-primary")
            , HP.id "simulate-cascade"
            , HE.onClick \_ -> SimulateCascade
            ]
            [ HH.text ("Simulate Cascade (" <> show (length state.selectedLines) <> " lines)") ]
        , HH.button
            [ HP.class_ (H.ClassName "btn btn-secondary")
            , HE.onClick \_ -> ClearSelection
            ]
            [ HH.text "Clear Selection" ]
        ]
    , HH.div [ HP.class_ (H.ClassName "status"), HP.id "status" ]
        [ HH.text state.statusMessage ]
    ]

renderInfoPanel :: forall m. State -> H.ComponentHTML Action () m
renderInfoPanel state =
  HH.div [ HP.class_ (H.ClassName "panel info-panel") ]
    [ renderNetworkStats state
    , renderContingencyInfo state
    ]

renderNetworkStats :: forall m. State -> H.ComponentHTML Action () m
renderNetworkStats state =
  HH.div [ HP.class_ (H.ClassName "info-section") ]
    [ HH.h4_ [ HH.text (if isJust state.cascade then "Network Statistics (after the cascade)" else "Network Statistics") ]
    , case state.network of
        Nothing -> HH.text "..."
        Just network ->
          HH.dl [ HP.class_ (H.ClassName "stats"), HP.id "network-stats" ]
            [ HH.dt_ [ HH.text "Total Load" ]
            , HH.dd [ HP.id "total-load" ] [ HH.text (decimals 2 network.totalLoadMw <> " MW") ]
            , HH.dt_ [ HH.text "Total Generation" ]
            , HH.dd_ [ HH.text (decimals 2 network.totalGenMw <> " MW") ]
            , HH.dt_ [ HH.text "Losses" ]
            , HH.dd_ [ HH.text (decimals 2 network.totalLossMw <> " MW") ]
            , HH.dt_ [ HH.text "Buses" ]
            , HH.dd_ [ HH.text (show (length network.buses)) ]
            , HH.dt_ [ HH.text "Branches" ]
            , HH.dd_ [ HH.text (show (length network.branches)) ]
            , HH.dt_ [ HH.text "Converged" ]
            , HH.dd_ [ HH.text (if network.converged then "Yes" else "No") ]
            ]
    ]

renderContingencyInfo :: forall m. State -> H.ComponentHTML Action () m
renderContingencyInfo state =
  HH.div [ HP.class_ (H.ClassName "info-section") ]
    [ HH.h4_ [ HH.text "Contingency Analysis" ]
    , case state.contingency of
        Nothing -> HH.p_ [ HH.text "Click 'N-1 Analysis' to run" ]
        Just report ->
          HH.div [ HP.class_ (H.ClassName "contingency-summary"), HP.id "contingency-summary" ]
            [ HH.span [ HP.class_ (H.ClassName "critical") ]
                [ HH.text (show report.criticalCount <> " Critical") ]
            , HH.span [ HP.class_ (H.ClassName "warning") ]
                [ HH.text (show report.warningCount <> " Warning") ]
            , HH.span [ HP.class_ (H.ClassName "safe") ]
                [ HH.text (show report.safeCount <> " Safe") ]
            ]
    ]

handleAction :: forall o m. MonadAff m => Action -> H.HalogenM State Action () o m Unit
handleAction = case _ of
  Initialize -> do
    state <- H.get
    liftAff (Loader.fetchNetwork state.loadFactor) >>= case _ of
      Left err -> H.modify_ _ { phase = Error err }
      Right network -> do
        H.modify_ _ { phase = Ready, network = Just network, statusMessage = "Ready" }
        liftEffect $ NetworkGraph.create "#network-container" network NetworkGraph.defaultConfig
        { emitter, listener } <- liftEffect HS.create
        void $ H.subscribe emitter
        liftEffect $ NetworkGraph.setLineClickCallback \lineId ->
          HS.notify listener (LineClicked (BranchId lineId))

  -- A new operating point is a new experiment: the picture is re-solved, and
  -- the N-1 and cascade results, which were for the old one, are dropped.
  SetLoadFactor raw -> case fromString raw of
    Nothing -> pure unit
    Just factor -> do
      let loadFactor = LoadFactor factor
      H.modify_ _ { loadFactor = loadFactor, statusMessage = "Solving..." }
      liftAff (Loader.fetchNetwork loadFactor) >>= case _ of
        Left err -> H.modify_ _ { statusMessage = "Error: " <> err }
        Right network -> do
          H.modify_ _
            { network = Just network
            , contingency = Nothing
            , cascade = Nothing
            , statusMessage = "Solved at load factor " <> decimals 2 factor
            }
          liftEffect $ NetworkGraph.update "#network-container" network
          liftEffect $ CascadeTimeline.clear "#cascade-container"

  RunContingency -> do
    state <- H.modify _ { statusMessage = "Running N-1 contingency analysis..." }
    liftAff (Loader.fetchContingency state.loadFactor) >>= case _ of
      Left err -> H.modify_ _ { statusMessage = "Error: " <> err }
      Right report -> do
        -- The answer is for the load factor it was asked at. If the slider
        -- has moved since, it describes a network no longer on the page.
        current <- H.gets _.loadFactor
        when (current == state.loadFactor) do
          H.modify_ _ { contingency = Just report, statusMessage = "N-1 analysis complete" }

  SimulateCascade -> do
    state <- H.get
    case state.selectedLines of
      [] -> H.modify_ _ { statusMessage = "Select lines first (click on lines)" }
      selected -> do
        H.modify_ _ { statusMessage = "Simulating cascade..." }
        liftAff (Loader.simulateCascade state.loadFactor selected) >>= case _ of
          Left err -> H.modify_ _ { statusMessage = "Error: " <> err }
          Right report -> do
            current <- H.gets _.loadFactor
            when (current == state.loadFactor) do
              H.modify_ _
                { cascade = Just report
                -- The figures beside the picture are the picture's: the
                -- network as the cascade left it.
                , network = Just report.finalNetwork
                , statusMessage = cascadeSummary report
                }
              liftEffect $ CascadeTimeline.create "#cascade-container" report
              liftEffect $ NetworkGraph.update "#network-container" report.finalNetwork

  LineClicked lineId -> do
    state <- H.modify \s -> s { selectedLines = toggle lineId s.selectedLines }
    H.modify_ _ { statusMessage = show (length state.selectedLines) <> " lines selected" }

  ClearSelection -> do
    H.modify_ _ { selectedLines = [], statusMessage = "Selection cleared" }
    liftEffect NetworkGraph.clearSelection

-- | What a cascade came to. A network that stopped solving is said to have
-- | done so: its load-shed figure is only what was counted before that.
cascadeSummary :: CascadeReport -> String
cascadeSummary report
  | not report.converged =
      "Cascade: " <> show report.totalLinesLost
        <> " more lines lost, then the power flow no longer solves (collapse)"
  | otherwise =
      "Cascade: " <> show report.totalLinesLost <> " more lines lost, "
        <> decimals 2 report.totalLoadLostMw
        <> " MW shed"

toggle :: forall a. Eq a => a -> Array a -> Array a
toggle x xs
  | elem x xs = filter (_ /= x) xs
  | otherwise = snoc xs x

decimals :: Int -> Number -> String
decimals n = toStringWith (fixed n)
