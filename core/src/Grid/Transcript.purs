-- | A solver's calls, written down, and played back.
-- |
-- | This is what lets the analysis be run on JavaScript, where there is no
-- | pandapower. The Python column runs the scenarios once with a recording
-- | solver and writes every request and response as JSON; the JavaScript
-- | test hands the same scenarios a solver that answers from that record.
-- | Same source on both backends, same solver answers, so the analysis's own
-- | answers must be the same text. That is the differential method the
-- | backends use one level down, applied to this program's logic.
module Grid.Transcript
  ( Call
  , callCodec
  , Transcript
  , transcriptCodec
  , recording
  , distinctCalls
  , ReplayFailure(..)
  , describeReplayFailure
  , replaying
  ) where

import Prelude

import Data.Argonaut.Core (Json, stringify)
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Array as Array
import Data.Either (Either(..), note)
import Data.Map as Map
import Data.Set as Set
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Ref as Ref
import Grid.Solver (Solver, caseDataCodec, flowsCodec, solveResultCodec, solveSpecCodec, sweepResultCodec, sweepSpecCodec)
import Grid.Types (caseNameCodec)

-- | One call: which operation, what was asked, what came back.
type Call = { operation :: String, request :: Json, response :: Json }

-- | A run of the scenarios: the solver's side of it, and the analysis's.
type Transcript = { calls :: Array Call, answers :: Json }

callCodec :: CA.JsonCodec Call
callCodec = CAR.object "Call" { operation: CA.string, request: CA.json, response: CA.json }

transcriptCodec :: CA.JsonCodec Transcript
transcriptCodec = CAR.object "Transcript"
  { calls: CA.array callCodec
  , answers: CA.json
  }

-- | A solver that does what the given one does and writes each call down.
recording :: Solver Effect -> Effect { solver :: Solver Effect, calls :: Effect (Array Call) }
recording inner = do
  log <- Ref.new []
  let
    record :: forall a b. String -> CA.JsonCodec a -> CA.JsonCodec b -> (a -> Effect b) -> a -> Effect b
    record operation requestCodec responseCodec call request = do
      response <- call request
      Ref.modify_
        (_ <> [ { operation, request: CA.encode requestCodec request, response: CA.encode responseCodec response } ])
        log
      pure response
  pure
    { solver:
        { describe: record "describe" caseNameCodec caseDataCodec inner.describe
        , solve: record "solve" solveSpecCodec solveResultCodec inner.solve
        , flows: record "flows" solveSpecCodec flowsCodec inner.flows
        , sweep: record "sweep" sweepSpecCodec sweepResultCodec inner.sweep
        }
    , calls: Ref.read log
    }

-- | The calls with each question kept once, at its first asking. A solver's
-- | answer to a question does not depend on when it is asked (`Grid.Solver`),
-- | so a later asking adds nothing a replay can use.
distinctCalls :: Array Call -> Array Call
distinctCalls calls = (Array.foldl keep { seen: Set.empty, kept: [] } calls).kept
  where
  keep acc call =
    let
      asked = key call.operation call.request
    in
      if Set.member asked acc.seen then acc
      else { seen: Set.insert asked acc.seen, kept: Array.snoc acc.kept call }

-- | Why a replaying solver could not answer.
-- |
-- | - `NotRecorded`: the record does not hold this question. On the
-- |   differential test that means the two runs asked different questions;
-- |   on the stepper page it means the state was never recorded, and only the
-- |   real solver can answer it.
-- | - `AnswerUndecodable`: the record holds the question, but its answer does
-- |   not decode as the operation's result. The record is damaged.
data ReplayFailure
  = NotRecorded { operation :: String, request :: Json }
  | AnswerUndecodable { operation :: String, why :: String }

describeReplayFailure :: ReplayFailure -> String
describeReplayFailure = case _ of
  NotRecorded asked -> "not in the transcript: " <> key asked.operation asked.request
  AnswerUndecodable bad -> bad.operation <> ": " <> bad.why

-- | A solver that answers from a record. A request that was not recorded
-- | is a `NotRecorded` failure, not a guess: the run on this side has asked
-- | something the run on the other side did not.
replaying :: Array Call -> Solver (Either ReplayFailure)
replaying calls =
  { describe: answer "describe" caseNameCodec caseDataCodec
  , solve: answer "solve" solveSpecCodec solveResultCodec
  , flows: answer "flows" solveSpecCodec flowsCodec
  , sweep: answer "sweep" sweepSpecCodec sweepResultCodec
  }
  where
  table = Map.fromFoldable (map (\c -> Tuple (key c.operation c.request) c.response) calls)

  answer :: forall a b. String -> CA.JsonCodec a -> CA.JsonCodec b -> a -> Either ReplayFailure b
  answer operation requestCodec responseCodec request = do
    let encoded = CA.encode requestCodec request
    response <- note (NotRecorded { operation, request: encoded }) (Map.lookup (key operation encoded) table)
    case CA.decode responseCodec response of
      Left err -> Left (AnswerUndecodable { operation, why: CA.printJsonDecodeError err })
      Right decoded -> Right decoded

-- | How a call is looked up: its operation and its request, as text.
key :: String -> Json -> String
key operation request = operation <> " " <> stringify request
