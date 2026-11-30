-- | Calls to the Grid Explorer API, decoded with the codecs the API encodes
-- | with (`Grid.Api`). The page has no codec of its own for any answer.
module GE.Data.Loader
  ( Failure(..)
  , failureText
  , fetchNetwork
  , fetchContingency
  , fetchProtection
  ) where

import Prelude

import Affjax (Error, Response)
import Affjax.StatusCode (StatusCode(..))
import Affjax.RequestBody as RequestBody
import Affjax.ResponseFormat as ResponseFormat
import Affjax.Web as AX
import Data.Argonaut.Parser (jsonParser)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Maybe (Maybe(..))
import Data.Newtype (unwrap)
import Effect.Aff (Aff)
import Grid.Api (ContingencyReport, ProtectionReport, ProtectionRequest, contingencyPath, contingencyReportCodec, envelopeCodec, failureCodec, loadFactorParam, networkPath, protectionPath, protectionReportCodec, protectionRequestCodec)
import Grid.Types (LoadFactor, NetworkState, networkStateCodec)

-- | Why an answer did not come.
-- |
-- | - `Unreachable`: there is no API behind `/api` here. The request did
-- |   not get through, or the page's server said the API is down (502, 503,
-- |   504), or a plain file server answered that it has no such file (404),
-- |   or what came back is not the API's JSON. The page is being served
-- |   without its API: the hosted copy, a static server.
-- | - `Refused`: the API answered and refused, with its reason.
-- | - `Malformed`: the API answered with something its codec does not read.
data Failure
  = Unreachable
  | Refused String
  | Malformed String

failureText :: Failure -> String
failureText = case _ of
  Unreachable -> "The API is not answering here."
  Refused why -> why
  Malformed why -> "The API's answer does not decode: " <> why

-- | The solved network at a load factor.
fetchNetwork :: LoadFactor -> Aff (Either Failure NetworkState)
fetchNetwork loadFactor =
  answer networkStateCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor networkPath)

-- | N-1 over every branch, at a load factor.
fetchContingency :: LoadFactor -> Aff (Either Failure ContingencyReport)
fetchContingency loadFactor =
  answer contingencyReportCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor contingencyPath)

-- | A protection run: `POST /api/protection`, encoded and decoded with
-- | `Grid.Api`'s codecs.
fetchProtection :: ProtectionRequest -> Aff (Either Failure ProtectionReport)
fetchProtection request =
  answer protectionReportCodec
    <$> AX.post ResponseFormat.string protectionPath (Just (RequestBody.json (CA.encode protectionRequestCodec request)))

-- | Same origin: `serve.mjs` forwards /api to the Python process.
withLoadFactor :: LoadFactor -> String -> String
withLoadFactor loadFactor path = path <> "?" <> loadFactorParam <> "=" <> show (unwrap loadFactor)

-- | Unwrap the envelope, turning every way of failing into a `Failure`.
answer :: forall a. CA.JsonCodec a -> Either Error (Response String) -> Either Failure a
answer codec = case _ of
  Left _ -> Left Unreachable
  Right response
    | absent response.status -> Left Unreachable
    | otherwise -> do
        json <- case jsonParser response.body of
          Left _ -> Left Unreachable
          Right json -> Right json
        -- `success` and `error` are read first: a refusal carries no `data`.
        verdict <- case CA.decode failureCodec json of
          Left _ -> Left Unreachable
          Right verdict -> Right verdict
        if not verdict.success then Left (Refused verdict.error)
        else case CA.decode (envelopeCodec "Answer" codec) json of
          Left err -> Left (Malformed (CA.printJsonDecodeError err))
          Right envelope -> Right envelope.data
  where
  absent (StatusCode code) = code == 404 || code == 502 || code == 503 || code == 504
