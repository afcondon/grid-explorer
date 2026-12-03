-- | The Stepper page (`/stepper/`), whose visible name is "The Relays".
-- |
-- | The app is mounted in `#app`, not appended to the body: the page's
-- | static section on how the replay works (`#how`) follows it in
-- | `stepper/index.html`, and must stay below it. A page without `#app`
-- | (an old copy of the HTML) still gets the app, at the end of the body.
module GE.Stepper.Main where

import Prelude

import Data.Maybe (fromMaybe)
import Effect (Effect)
import GE.Stepper.App as App
import Halogen.Aff as HA
import Halogen.VDom.Driver (runUI)
import Web.DOM.ParentNode (QuerySelector(..))

main :: Effect Unit
main = HA.runHalogenAff do
  body <- HA.awaitBody
  app <- HA.selectElement (QuerySelector "#app")
  runUI App.component unit (fromMaybe body app)
