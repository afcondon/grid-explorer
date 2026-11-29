-- | What the API accepts, decided here and not in the HTTP binding.
-- |
-- | FFI-free. Each function takes what the request said (`Param`) and answers
-- | either a value the analysis can use or the sentence to send back.
module Grid.Request
  ( loadFactorRange
  , loadFactorIn
  , failuresIn
  ) where

import Prelude

import Data.Array (elem, filter, nub, null)
import Data.Either (Either(..))
import Data.Number (isFinite)
import Data.String (joinWith)
import Server.Flask (Param(..))

-- | Load factors the API will solve. The lower bound keeps the case a
-- | network with load on it; the upper is well past where case30 stops
-- | converging, which is itself an answer worth being able to ask for.
loadFactorRange :: { min :: Number, max :: Number }
loadFactorRange = { min: 0.1, max: 3.0 }

-- | The load factor of a request, or the default when it names none.
-- |
-- | `isFinite` is asked first and separately. A NaN would fail neither bound
-- | reliably: how `nan < x` answers depends on whether the comparison was
-- | inlined, and the backends differ on that.
loadFactorIn :: Number -> Param Number -> Either String Number
loadFactorIn fallback = case _ of
  Absent -> Right fallback
  Malformed why -> Left why
  Present lf
    | not (isFinite lf) -> Left "loadFactor must be a finite number"
    | lf < loadFactorRange.min || lf > loadFactorRange.max ->
        Left ("loadFactor must be between " <> show loadFactorRange.min <> " and " <> show loadFactorRange.max)
    | otherwise -> Right lf

-- | The branches a cascade starts with out, each named once, all of them
-- | branches the network has.
failuresIn :: Array Int -> Param (Array Int) -> Either String (Array Int)
failuresIn known = case _ of
  Absent -> Left "initialFailures is required: an array of branch ids"
  Malformed why -> Left why
  Present ids ->
    let
      unknown = filter (\i -> not (elem i known)) (nub ids)
    in
      if null unknown then Right (nub ids)
      else Left ("no such branch: " <> joinWith ", " (map show unknown))
