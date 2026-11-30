-- | What the stepper loads: the two device artifacts and one recording per
-- | load factor, as static files beside the page (`data/`). No API.
module GE.Stepper.Data
  ( fetchMachines
  , fetchRecording
  ) where

import Prelude

import Affjax.ResponseFormat as ResponseFormat
import Affjax.StatusCode (StatusCode(..))
import Affjax.Web as AX
import Data.Either (Either(..))
import Effect.Aff (Aff)
import Grid.Api (overcurrentRelay, underVoltageShedding)
import Grid.Protection (Machines, machineFile, machinesFrom)
import Grid.Stepper (Recording, recordingFile, recordingFromText)
import Grid.Types (LoadFactor)

-- | The device artifacts the simulation runs, the same files as
-- | `devices/machines/`, decoded with the API's own decoder.
fetchMachines :: Aff (Either String Machines)
fetchMachines = do
  overcurrent <- fetchText ("data/machines/" <> machineFile overcurrentRelay)
  underVoltage <- fetchText ("data/machines/" <> machineFile underVoltageShedding)
  pure do
    o <- overcurrent
    u <- underVoltage
    machinesFrom { overcurrent: o, underVoltage: u }

-- | One load factor's recorded solver answers.
fetchRecording :: LoadFactor -> Aff (Either String Recording)
fetchRecording loadFactor = do
  text <- fetchText ("data/" <> recordingFile loadFactor)
  pure (text >>= recordingFromText)

fetchText :: String -> Aff (Either String String)
fetchText path =
  AX.get ResponseFormat.string path <#> case _ of
    Left err -> Left (path <> ": " <> AX.printError err)
    Right response -> case response.status of
      StatusCode 200 -> Right response.body
      StatusCode code -> Left (path <> ": HTTP " <> show code)
