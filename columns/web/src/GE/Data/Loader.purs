-- | Calls to the Grid Explorer API, decoded with the codecs the API encodes
-- | with (`Grid.Api`). The page has no codec of its own for any answer.
module GE.Data.Loader
  ( fetchNetwork
  , fetchContingency
  , fetchProtection
  ) where

import Prelude

import Affjax (Error, Response)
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

-- | The solved network at a load factor.
fetchNetwork :: LoadFactor -> Aff (Either String NetworkState)
fetchNetwork loadFactor =
  answer networkStateCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor networkPath)

-- | N-1 over every branch, at a load factor.
fetchContingency :: LoadFactor -> Aff (Either String ContingencyReport)
fetchContingency loadFactor =
  answer contingencyReportCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor contingencyPath)

-- | A protection run: `POST /api/protection`, encoded and decoded with
-- | `Grid.Api`'s codecs.
fetchProtection :: ProtectionRequest -> Aff (Either String ProtectionReport)
fetchProtection request =
  answer protectionReportCodec
    <$> AX.post ResponseFormat.string protectionPath (Just (RequestBody.json (CA.encode protectionRequestCodec request)))

-- | Same origin: `serve.mjs` forwards /api to the Python process.
withLoadFactor :: LoadFactor -> String -> String
withLoadFactor loadFactor path = path <> "?" <> loadFactorParam <> "=" <> show (unwrap loadFactor)

-- | Unwrap the envelope, turning every way of failing into a message.
answer :: forall a. CA.JsonCodec a -> Either Error (Response String) -> Either String a
answer codec = case _ of
  Left err -> Left ("Request failed: " <> AX.printError err)
  Right response -> do
    json <- case jsonParser response.body of
      Left _ -> Left "the API's answer is not JSON"
      Right json -> Right json
    -- `success` and `error` are read first: a refusal carries no `data`.
    verdict <- decoded (CA.decode failureCodec json)
    if not verdict.success then Left verdict.error
    else _.data <$> decoded (CA.decode (envelopeCodec "Answer" codec) json)
  where
  decoded :: forall b. Either CA.JsonDecodeError b -> Either String b
  decoded = case _ of
    Left err -> Left (CA.printJsonDecodeError err)
    Right value -> Right value
