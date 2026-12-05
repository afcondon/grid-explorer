-- | The Stepper page, whose visible name is "The Relays": pandapower's
-- | replay at `/py/stepper/`, PowerModels' at `/jl/stepper/`.
-- |
-- | The app is mounted in `#app`, not appended to the body: the page's
-- | static section on how the replay works (`#how`) follows it in the
-- | page's `index.html`, and must stay below it. `#app` also says which
-- | replay the page is (`data-replay`: "pandapower" or "powermodels"; see
-- | `GE.Shell.Replay`). A page without `#app` (an old copy of the HTML), or
-- | without the attribute, is pandapower's, and still gets the app, at the
-- | end of the body.
module GE.Stepper.Main where

import Prelude

import Data.Maybe (fromMaybe)
import Data.Traversable (traverse)
import Effect (Effect)
import Effect.Class (liftEffect)
import GE.Shell (Replay(..), replayFromName)
import GE.Stepper.App as App
import Halogen.Aff as HA
import Halogen.VDom.Driver (runUI)
import Web.DOM.Element (getAttribute)
import Web.DOM.ParentNode (QuerySelector(..))
import Web.HTML.HTMLElement as HTMLElement

main :: Effect Unit
main = HA.runHalogenAff do
  body <- HA.awaitBody
  app <- HA.selectElement (QuerySelector "#app")
  named <- liftEffect (traverse (getAttribute "data-replay" <<< HTMLElement.toElement) app)
  let replay = fromMaybe OfPandapower (join named >>= replayFromName)
  runUI App.component replay (fromMaybe body app)
