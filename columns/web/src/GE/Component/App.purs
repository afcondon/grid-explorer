-- | The Grid Explorer page: the network, the load-factor knob and N-1.
-- |
-- | The old threshold cascade was retired with its endpoint in phase 2 of the
-- | rework; the protection simulation that replaced it (`POST
-- | /api/protection`) is drawn by the page's phase 3 rewrite, not here.
module GE.Component.App where

import Prelude

import Data.Array (length)
import Data.Either (Either(..))
import Data.Maybe (Maybe(..))
import Data.Number (fromString)
import Data.Number.Format (fixed, toStringWith)
import Effect.Aff.Class (class MonadAff, liftAff)
import Effect.Class (liftEffect)
import GE.Data.Loader as Loader
import GE.Types (AppPhase(..))
import GE.Viz.NetworkGraph as NetworkGraph
import Data.Newtype (unwrap)
import Grid.Api (ContingencyReport)
import Grid.Types (LoadFactor(..), NetworkState)
import Halogen as H
import Halogen.HTML as HH
import Halogen.HTML.Events as HE
import Halogen.HTML.Properties as HP

type State =
  { phase :: AppPhase
  , loadFactor :: LoadFactor
  , network :: Maybe NetworkState
  , contingency :: Maybe ContingencyReport
  , statusMessage :: String
  }

data Action
  = Initialize
  | SetLoadFactor String
  | RunContingency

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
              , HH.div [ HP.id "network-container" ] []
              ]
          , renderInfoPanel state
          ]
      ]

renderHeader :: forall m. H.ComponentHTML Action () m
renderHeader =
  HH.header_
    [ HH.h1_ [ HH.text "Grid Explorer" ]
    , HH.p [ HP.class_ (H.ClassName "subtitle") ]
        [ HH.text "IEEE 30-bus network: power flow and N-1" ]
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
    [ HH.h4_ [ HH.text "Network Statistics" ]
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

  -- A new operating point is a new experiment: the picture is re-solved, and
  -- the N-1 results, which were for the old one, are dropped.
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
            , statusMessage = "Solved at load factor " <> decimals 2 factor
            }
          liftEffect $ NetworkGraph.update "#network-container" network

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

decimals :: Int -> Number -> String
decimals n = toStringWith (fixed n)
