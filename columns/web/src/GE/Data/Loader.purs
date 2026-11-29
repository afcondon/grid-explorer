-- | Calls to the Grid Explorer API, decoded with the codecs the API encodes
-- | with (`Grid.Api`).
module GE.Data.Loader
  ( fetchNetwork
  , fetchContingency
  , ProtectionSource(..)
  , protectionSource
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
import Affjax.StatusCode (StatusCode(..))
import GE.Protection.Wire (ProtectionAnswer, ProtectionRequest, fixtureName, protectionAnswerCodec, protectionRequestCodec)
import Grid.Api (ContingencyReport, contingencyPath, contingencyReportCodec, envelopeCodec, failureCodec, loadFactorParam, networkPath)
import Grid.Types (LoadFactor, NetworkState, networkStateCodec)

-- | The solved network at a load factor.
fetchNetwork :: LoadFactor -> Aff (Either String NetworkState)
fetchNetwork loadFactor =
  answer networkStateCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor networkPath)

-- | N-1 over every branch, at a load factor.
fetchContingency :: LoadFactor -> Aff (Either String ContingencyReport)
fetchContingency loadFactor =
  answer contingencyReportCodec <$> AX.get ResponseFormat.string (withLoadFactor loadFactor contingencyPath)

-- | Where protection runs come from.
-- |
-- | `Endpoint path` posts the request there: the API's protection endpoint,
-- | once it exists (`devices/INTEGRATION.md` proposes `/api/protection`).
-- | `Fixture directory` reads a run generated ahead of time
-- | (`columns/web/fixtures/`), named for the request by
-- | `GE.Protection.Wire.fixtureName`: the same envelope and the same codec
-- | as the endpoint's answer, so nothing else in the page knows which it is.
data ProtectionSource
  = Endpoint String
  | Fixture String

-- | **The one constant to change** when the API serves protection runs:
-- | `Endpoint "/api/protection"`.
protectionSource :: ProtectionSource
protectionSource = Fixture "fixtures/protection"

-- | A protection run: these branches forced out at time zero.
fetchProtection :: ProtectionRequest -> Aff (Either String ProtectionAnswer)
fetchProtection request = case protectionSource of
  Endpoint path ->
    answer protectionAnswerCodec
      <$> AX.post ResponseFormat.string path (Just (RequestBody.json (CA.encode protectionRequestCodec request)))
  Fixture directory -> do
    result <- AX.get ResponseFormat.string (directory <> "/" <> fixtureName request)
    pure case result of
      Right response | response.status == StatusCode 404 ->
        Left ("No precomputed run for this request (" <> fixtureName request <> "). Until the API serves protection runs, the page has them for each line out alone at load factor 0.70.")
      _ -> answer protectionAnswerCodec result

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
