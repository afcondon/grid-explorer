-- | The analysis on JavaScript, against the solver's answers recorded on
-- | Python.
-- |
-- |   node columns/node/run.mjs <transcript.json> <machines directory>
-- |
-- | The transcript holds every call the scenarios made to pandapower and the
-- | answers the analysis gave, both from a run under purepy. Here the same
-- | scenarios (`Grid.Scenarios.answers`) run again, compiled by purs, with a
-- | solver that answers from the transcript. The analysis's answers must be
-- | the same text, byte for byte. A request the transcript does not hold is
-- | a failure too: it means the two runs asked different questions.
-- |
-- | The protection runs read the device artifacts from the machines
-- | directory, as the API does at start-up; the solver's answers for them
-- | (`flows`) are in the transcript like every other call.
module Test.Main where

import Prelude

import Data.Argonaut.Core (stringify)
import Data.Argonaut.Parser (jsonParser)
import Data.Array (index, length)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Maybe (Maybe(..))
import Data.String.CodeUnits (charAt, drop, take)
import Data.String.CodeUnits as String
import Effect (Effect)
import Effect.Console (log)
import Grid.Protection (machineFile, machinesFrom)
import Grid.Api (overcurrentRelay, underVoltageShedding)
import Grid.Scenarios (answers)
import Grid.Transcript (describeReplayFailure, replaying, transcriptCodec)
import Node.Encoding (Encoding(..))
import Node.FS.Sync (readTextFile)
import Node.Process (argv, exit')

main :: Effect Unit
main = do
  args <- argv
  case index args 2, index args 3 of
    Just path, Just machinesDirectory -> do
      text <- readTextFile UTF8 path
      overcurrent <- readTextFile UTF8 (machinesDirectory <> "/" <> machineFile overcurrentRelay)
      underVoltage <- readTextFile UTF8 (machinesDirectory <> "/" <> machineFile underVoltageShedding)
      case machinesFrom { overcurrent, underVoltage }, jsonParser text of
        Left why, _ -> fail why
        _, Left why -> fail ("the transcript is not JSON: " <> why)
        Right machines, Right json -> case CA.decode transcriptCodec json of
          Left err -> fail ("the transcript does not decode: " <> CA.printJsonDecodeError err)
          Right transcript -> case answers machines (replaying transcript.calls) of
            Left why -> fail (describeReplayFailure why)
            Right mine -> do
              let
                expected = stringify transcript.answers
                actual = stringify mine
              if actual == expected then
                log ("PASS  the analysis on JavaScript gives Python's answers, byte for byte ("
                  <> show (length transcript.calls) <> " solver calls replayed, "
                  <> show (String.length expected) <> " characters of answers)")
              else do
                let at = firstDifference expected actual
                fail ("the answers differ from character " <> show at
                  <> ":\n  python: " <> excerpt at expected <> "\n  js:     " <> excerpt at actual)
    _, _ -> fail "usage: run.mjs <transcript.json> <machines directory>"
  where
  fail why = do
    log ("FAIL  " <> why)
    exit' 1

firstDifference :: String -> String -> Int
firstDifference a b = go 0
  where
  go i
    | i >= String.length a || i >= String.length b = i
    | charAt i a /= charAt i b = i
    | otherwise = go (i + 1)

excerpt :: Int -> String -> String
excerpt at s = take 160 (drop (max 0 (at - 40)) s)
