-- | Force-directed network graph, drawn by D3 in the foreign file.
-- | Shows power grid buses (nodes) and lines (edges) with coordinated highlighting
module GE.Viz.NetworkGraph
  ( NetworkGraphConfig
  , defaultConfig
  , create
  , update
  , updateHighlight
  , clearHighlight
  , clearSelection
  , setLineClickCallback
  , getSelectedLines
  ) where

import Prelude

import Data.Function.Uncurried (Fn2, Fn3, runFn2, runFn3)
import Effect (Effect)

import Grid.Types (SolveOutcome)

-- | Configuration for network graph
type NetworkGraphConfig =
  { width :: Number
  , height :: Number
  , nodeRadius :: Number
  , margin :: { top :: Number, right :: Number, bottom :: Number, left :: Number }
  }

-- | Default configuration
defaultConfig :: NetworkGraphConfig
defaultConfig =
  { width: 700.0
  , height: 500.0
  , nodeRadius: 8.0
  , margin: { top: 40.0, right: 40.0, bottom: 40.0, left: 40.0 }
  }

-- | Line click callback type
type LineClickCallback = Int -> Effect Unit

-- | Create the network graph in a container
-- | Returns an Effect that initializes the visualization
foreign import createImpl :: Fn3 String SolveOutcome NetworkGraphConfig (Effect Unit)

create :: String -> SolveOutcome -> NetworkGraphConfig -> Effect Unit
create selector network config = runFn3 createImpl selector network config

-- | Update the visualization with new network data
foreign import updateImpl :: Fn2 String SolveOutcome (Effect Unit)

update :: String -> SolveOutcome -> Effect Unit
update selector network = runFn2 updateImpl selector network

-- | Highlight specific buses (from external selection)
foreign import updateBusHighlight :: Array Int -> Effect Unit

-- | Highlight specific lines (from external selection)
foreign import updateLineHighlight :: Array Int -> Effect Unit

-- | Update highlight for buses or lines
updateHighlight :: { buses :: Array Int, lines :: Array Int } -> Effect Unit
updateHighlight h = do
  updateBusHighlight h.buses
  updateLineHighlight h.lines

-- | Clear all highlights
foreign import clearHighlight :: Effect Unit

-- | Clear line selection (for cascade simulation)
foreign import clearSelection :: Effect Unit

-- | Set callback for when a line is clicked (for cascade simulation)
foreign import setLineClickCallbackImpl :: (Int -> Effect Unit) -> Effect Unit

setLineClickCallback :: LineClickCallback -> Effect Unit
setLineClickCallback = setLineClickCallbackImpl

-- | Get currently selected lines (for cascade simulation)
foreign import getSelectedLines :: Effect (Array Int)
