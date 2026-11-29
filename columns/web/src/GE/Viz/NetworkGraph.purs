-- | Force-directed network graph, drawn by D3 in the foreign file.
-- |
-- | The foreign file is handed a view: plain records with the field names it
-- | has always read, built here from the API's types, so the closed sets
-- | reach it as their wire labels and nothing in JavaScript depends on how
-- | PureScript represents an ADT. Phase 3 replaces the drawing.
module GE.Viz.NetworkGraph
  ( NetworkGraphConfig
  , defaultConfig
  , create
  , update
  , clearSelection
  , setLineClickCallback
  ) where

import Prelude

import Data.Argonaut.Core (toString)
import Data.Array (length, mapWithIndex)
import Data.Codec.Argonaut as CA
import Data.Function.Uncurried (Fn2, Fn3, runFn2, runFn3)
import Data.Int (toNumber)
import Data.Maybe (fromMaybe)
import Data.Newtype (unwrap)
import Data.Number (cos, pi, sin)
import Effect (Effect)
import Grid.Types (BranchKind(..), NetworkState, busTypeCodec)

type NetworkGraphConfig =
  { width :: Number
  , height :: Number
  , nodeRadius :: Number
  , margin :: { top :: Number, right :: Number, bottom :: Number, left :: Number }
  }

defaultConfig :: NetworkGraphConfig
defaultConfig =
  { width: 700.0
  , height: 500.0
  , nodeRadius: 8.0
  , margin: { top: 40.0, right: 40.0, bottom: 40.0, left: 40.0 }
  }

type BusView =
  { id :: Int
  , name :: String
  , busType :: String
  , voltagePu :: Number
  , loadMw :: Number
  , hasGenerator :: Boolean
  , energised :: Boolean
  , x :: Number
  , y :: Number
  }

type LineView =
  { id :: Int
  , fromBus :: Int
  , toBus :: Int
  , loadingPercent :: Number
  , inService :: Boolean
  , energised :: Boolean
  , isTransformer :: Boolean
  }

type NetworkView = { buses :: Array BusView, lines :: Array LineView }

-- | The view of a network. Bus positions are only where the force layout
-- | starts: a circle. They used to come from the solver.
view :: NetworkState -> NetworkView
view network =
  { buses: mapWithIndex bus network.buses
  , lines: map line network.branches
  }
  where
  count = toNumber (length network.buses)
  bus i b =
    let
      angle = 2.0 * pi * toNumber i / count
      radius = 100.0 + 20.0 * toNumber (i `mod` 3)
    in
      { id: unwrap b.id
      , name: b.name
      , busType: fromMaybe "" (toString (CA.encode busTypeCodec b.busType))
      , voltagePu: b.voltagePu
      , loadMw: b.loadMw
      , hasGenerator: b.hasGenerator
      , energised: b.energised
      , x: cos angle * radius
      , y: sin angle * radius
      }
  line l =
    { id: unwrap l.id
    , fromBus: unwrap l.fromBus
    , toBus: unwrap l.toBus
    , loadingPercent: l.loadingPercent
    , inService: l.inService
    , energised: l.energised
    , isTransformer: l.kind == Transformer
    }

foreign import createImpl :: Fn3 String NetworkView NetworkGraphConfig (Effect Unit)

create :: String -> NetworkState -> NetworkGraphConfig -> Effect Unit
create selector network config = runFn3 createImpl selector (view network) config

foreign import updateImpl :: Fn2 String NetworkView (Effect Unit)

update :: String -> NetworkState -> Effect Unit
update selector network = runFn2 updateImpl selector (view network)

-- | Clear line selection (for cascade simulation)
foreign import clearSelection :: Effect Unit

foreign import setLineClickCallbackImpl :: (Int -> Effect Unit) -> Effect Unit

-- | Set callback for when a line is clicked.
setLineClickCallback :: (Int -> Effect Unit) -> Effect Unit
setLineClickCallback = setLineClickCallbackImpl
