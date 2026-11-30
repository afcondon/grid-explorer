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
  , Transcript
  , transcriptCodec
  , recording
  , replaying
  ) where

import Prelude

import Data.Argonaut.Core (Json, stringify)
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), note)
import Data.Map as Map
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Ref as Ref
import Grid.Solver (Solver, caseDataCodec, flowsCodec, solveResultCodec, solveSpecCodec, sweepResultCodec, sweepSpecCodec)
import Grid.Types (caseNameCodec)

-- | One call: which operation, what was asked, what came back.
type Call = { operation :: String, request :: Json, response :: Json }

-- | A run of the scenarios: the solver's side of it, and the analysis's.
type Transcript = { calls :: Array Call, answers :: Json }

transcriptCodec :: CA.JsonCodec Transcript
transcriptCodec = CAR.object "Transcript"
  { calls: CA.array (CAR.object "Call" { operation: CA.string, request: CA.json, response: CA.json })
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

-- | A solver that answers from a record. A request that was not recorded
-- | is an error, not a guess: the run on this side has asked something the
-- | run on the other side did not.
replaying :: Array Call -> Solver (Either String)
replaying calls =
  { describe: answer "describe" caseNameCodec caseDataCodec
  , solve: answer "solve" solveSpecCodec solveResultCodec
  , flows: answer "flows" solveSpecCodec flowsCodec
  , sweep: answer "sweep" sweepSpecCodec sweepResultCodec
  }
  where
  table = Map.fromFoldable (map (\c -> Tuple (key c.operation c.request) c.response) calls)
  key operation request = operation <> " " <> stringify request

  answer :: forall a b. String -> CA.JsonCodec a -> CA.JsonCodec b -> a -> Either String b
  answer operation requestCodec responseCodec request = do
    let asked = key operation (CA.encode requestCodec request)
    response <- note ("not in the transcript: " <> asked) (Map.lookup asked table)
    case CA.decode responseCodec response of
      Left err -> Left (operation <> ": " <> CA.printJsonDecodeError err)
      Right decoded -> Right decoded
