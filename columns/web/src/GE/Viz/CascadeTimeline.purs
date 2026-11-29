-- | Cascade Timeline Visualization
-- | Shows the progression of a cascading failure simulation
module GE.Viz.CascadeTimeline
  ( create
  , clear
  , update
  , setStepClickCallback
  ) where

import Prelude

import Data.Function.Uncurried (Fn2, runFn2)
import Effect (Effect)

import Grid.Api (CascadeReport)

-- | Step click callback type
type StepClickCallback = Int -> Effect Unit

-- | Create cascade timeline in container
foreign import createImpl :: Fn2 String CascadeReport (Effect Unit)

create :: String -> CascadeReport -> Effect Unit
create selector result = runFn2 createImpl selector result

-- | Update with new cascade data
foreign import updateImpl :: Fn2 String CascadeReport (Effect Unit)

update :: String -> CascadeReport -> Effect Unit
update selector result = runFn2 updateImpl selector result

-- | Set callback for step selection
foreign import setStepClickCallbackImpl :: (Int -> Effect Unit) -> Effect Unit

setStepClickCallback :: StepClickCallback -> Effect Unit
setStepClickCallback = setStepClickCallbackImpl

-- | Empty the container: the cascade it showed was for another operating point.
foreign import clear :: String -> Effect Unit
