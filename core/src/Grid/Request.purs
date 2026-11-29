-- | What the API accepts, decided here and not in the HTTP binding.
-- |
-- | The binding hands over text: a query parameter if there is one, and the
-- | request body. Each function here answers either a value the analysis can
-- | use or the sentence to send back.
module Grid.Request
  ( loadFactorRange
  , loadFactorChecked
  , loadFactorIn
  , SimulateParameters
  , simulateRequestIn
  ) where

import Prelude

import Data.Argonaut.Parser (jsonParser)
import Data.Array (elem, filter, nub, null)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Maybe (Maybe(..), maybe)
import Data.Newtype (unwrap)
import Data.Number (isFinite)
import Data.Number as Number
import Data.String (joinWith)
import Grid.Api (simulateRequestCodec)
import Grid.Solver (CaseData, branchElements, branchIdOf)
import Grid.Types (BranchId, LoadFactor(..))

-- | Load factors the API will solve. The lower bound keeps the case a
-- | network with load on it; the upper is well past where case30 stops
-- | converging, which is itself an answer worth being able to ask for.
loadFactorRange :: { min :: Number, max :: Number }
loadFactorRange = { min: 0.1, max: 3.0 }

-- | `isFinite` is asked first and separately. A NaN would fail neither bound
-- | reliably: how `nan < x` answers depends on whether the comparison was
-- | inlined.
loadFactorChecked :: LoadFactor -> Either String LoadFactor
loadFactorChecked (LoadFactor factor)
  | not (isFinite factor) = Left "loadFactor must be a finite number"
  | factor < loadFactorRange.min || factor > loadFactorRange.max =
      Left ("loadFactor must be between " <> show loadFactorRange.min <> " and " <> show loadFactorRange.max)
  | otherwise = Right (LoadFactor factor)

-- | The load factor named by a query parameter, or the default when there
-- | is none. `Data.Number.fromString` reads as JavaScript's `parseFloat`
-- | does, and answers nothing for NaN or an infinity.
loadFactorIn :: LoadFactor -> Maybe String -> Either String LoadFactor
loadFactorIn fallback = case _ of
  Nothing -> Right fallback
  Just raw -> case Number.fromString raw of
    Nothing -> Left ("loadFactor must be a finite number, not " <> show raw)
    Just factor -> loadFactorChecked (LoadFactor factor)

type SimulateParameters =
  { failures :: Array BranchId
  , loadFactor :: LoadFactor
  }

-- | The body of a cascade request: the branches it starts with out, each
-- | named once, all of them branches the network has; and the load factor.
simulateRequestIn :: CaseData -> LoadFactor -> String -> Either String SimulateParameters
simulateRequestIn caseData fallback body = do
  json <- case jsonParser body of
    Left _ -> Left "the request body is not JSON"
    Right json -> Right json
  request <- case CA.decode simulateRequestCodec json of
    Left err -> Left (CA.printJsonDecodeError err)
    Right request -> Right request
  loadFactor <- loadFactorChecked (maybe fallback identity request.loadFactor)
  let
    known = map branchIdOf (branchElements caseData)
    named = nub request.initialFailures
    unknown = filter (\i -> not (elem i known)) named
  if null unknown then Right { failures: named, loadFactor }
  else Left ("no such branch: " <> joinWith ", " (map (show <<< unwrap) unknown))
