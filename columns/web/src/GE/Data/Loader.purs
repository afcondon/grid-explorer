-- | Calls to the Grid Explorer API, decoded at the types the API answers at.
module GE.Data.Loader
  ( fetchNetwork
  , fetchContingency
  , simulateCascade
  ) where

import Prelude

import Affjax (Error, Response)
import Affjax.RequestBody as RequestBody
import Affjax.ResponseFormat as ResponseFormat
import Affjax.Web as AX
import Data.Argonaut.Core (Json)
import Data.Argonaut.Decode (class DecodeJson, decodeJson, printJsonDecodeError)
import Data.Argonaut.Encode (encodeJson)
import Data.Either (Either(..))
import Data.Maybe (Maybe(..))
import Effect.Aff (Aff)
import Grid.Api (CascadeReport, ContingencyReport, Envelope, Failure, SimulateRequest, contingencyPath, loadFactorParam, networkPath, simulatePath)
import Grid.Types (SolveOutcome)

-- | The solved network at a load factor.
fetchNetwork :: Number -> Aff (Either String SolveOutcome)
fetchNetwork loadFactor =
  answer <$> AX.get ResponseFormat.json (withLoadFactor loadFactor networkPath)

-- | N-1 over every branch, at a load factor.
fetchContingency :: Number -> Aff (Either String ContingencyReport)
fetchContingency loadFactor =
  answer <$> AX.get ResponseFormat.json (withLoadFactor loadFactor contingencyPath)

-- | A cascade seeded with a set of branches out.
simulateCascade :: Number -> Array Int -> Aff (Either String CascadeReport)
simulateCascade loadFactor initialFailures =
  answer <$> AX.post ResponseFormat.json simulatePath (Just (RequestBody.json (encodeJson request)))
  where
  request :: SimulateRequest
  request = { initialFailures, loadFactor }

-- | Same origin: `serve.mjs` forwards /api to the Python process.
withLoadFactor :: Number -> String -> String
withLoadFactor loadFactor path = path <> "?" <> loadFactorParam <> "=" <> show loadFactor

-- | Unwrap the envelope, turning every way of failing into a message.
answer :: forall a. DecodeJson (Envelope a) => Either Error (Response Json) -> Either String a
answer = case _ of
  Left err -> Left ("Request failed: " <> AX.printError err)
  Right response -> case decodeJson response.body of
    Left err -> Left (printJsonDecodeError err)
    -- `success` and `error` are read first: a refusal carries no `data`.
    Right (verdict :: Failure)
      | not verdict.success -> Left verdict.error
      | otherwise -> case decodeJson response.body of
          Left err -> Left (printJsonDecodeError err)
          Right (envelope :: Envelope a) -> Right envelope.data
