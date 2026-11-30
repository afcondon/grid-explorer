-- | The Stepper page (`/stepper/`).
module GE.Stepper.Main where

import Prelude

import Effect (Effect)
import GE.Stepper.App as App
import Halogen.Aff as HA
import Halogen.VDom.Driver (runUI)

main :: Effect Unit
main = HA.runHalogenAff do
  body <- HA.awaitBody
  runUI App.component unit body
