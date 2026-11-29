-- | The harness's entry point, on Node and on Python alike.
-- |
-- |   vectors <machines-dir> <out-dir>   Glassbox's conformance table for each
-- |                                      machine (`Glassbox.Conformance`)
-- |   test <machines-dir>                 the `TEST name: value` lines
-- |
-- | All the logic is in Glassbox and in `Test.Devices.Scenarios`. The foreign
-- | code (test/Main.js, ffi-py/Main_foreign.py) lists a directory, reads and
-- | writes a file and reads argv: four library calls each, no logic.
module Main where

import Prelude

import Data.Either (Either(..))
import Data.Foldable (for_)
import Effect (Effect)
import Effect.Console (log)
import Glassbox.Codec.JSON (parseSpec)
import Glassbox.Conformance (printSuite, suiteFor)
import Test.Devices.Scenarios (report)

foreign import machineNames :: String -> Effect (Array String)
foreign import readText :: String -> Effect String
foreign import writeText :: String -> String -> Effect Unit
foreign import arg :: Int -> Effect String

main :: Effect Unit
main = do
  mode <- arg 0
  case mode of
    "vectors" -> vectors
    "test" -> tests
    _ -> log "usage: (vectors <machines-dir> <out-dir>) | (test <machines-dir>)"

vectors :: Effect Unit
vectors = do
  inDir <- arg 1
  outDir <- arg 2
  names <- machineNames inDir
  for_ names \name -> do
    text <- readText (inDir <> "/" <> name <> ".json")
    case parseSpec text of
      Left err -> log (name <> ": DECODE FAILED: " <> err)
      Right spec -> do
        writeText (outDir <> "/" <> name <> ".json") (printSuite (suiteFor spec))
        log (name <> ".json written")

tests :: Effect Unit
tests = do
  inDir <- arg 1
  overcurrentText <- readText (inDir <> "/overcurrent-relay.json")
  underVoltageText <- readText (inDir <> "/under-voltage-shedding.json")
  case parseSpec overcurrentText, parseSpec underVoltageText of
    Right overcurrent, Right underVoltage -> for_ (report { overcurrent, underVoltage }) log
    Left err, _ -> log ("TEST load.overcurrent-relay: DECODE FAILED: " <> err)
    _, Left err -> log ("TEST load.under-voltage-shedding: DECODE FAILED: " <> err)
