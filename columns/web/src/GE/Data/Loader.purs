-- | Calls to the Grid Explorer API, decoded with the codecs the API encodes
-- | with (`Grid.Api`). The page has no codec of its own for any answer.
module GE.Data.Loader
  ( Failure(..)
  , failureText
  , fetchBackend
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
import Grid.Api (Backend, ContingencyReport, backendCodec, backendPath, ProtectionReport, ProtectionRequest, contingencyPath, contingencyReportCodec, envelopeCodec, failureCodec, loadFactorParam, networkPath, protectionPath, protectionReportCodec, protectionRequestCodec)
import Grid.Types (LoadFactor, NetworkState, networkStateCodec)

-- | Why an answer did not come. The line between the first and the rest is
-- | the line between "nothing is answering here" and "something answered,
-- | badly": only the first turns the Lab into its page for a copy of the site
-- | with no API behind it (`GE.Component.App`, `NoApi`).
-- |
-- | - `Unreachable`: no API is behind `/api` here. The request did not get
-- |   through; or the page's server said the API is down (502, 503, 504:
-- |   `serve.mjs` answers 502 when nothing listens on the API's port); or a
-- |   plain file server answered for a file it does not have, with a page
-- |   rather than JSON and a status under 500 (a 404, or the 200 and index
-- |   page a static host sends for a path it does not know). This is the
-- |   hosted copy of the site, or a static server.
-- | - `Refused`: the API answered and refused, with its reason.
-- | - `Malformed`: the API answered in its own shape with something its
-- |   codec does not read.
-- | - `Garbled`: something answered at `/api` but not in the API's shape:
-- |   JSON without the envelope, or a server error (500 and up, other than
-- |   the three above) with no JSON. Something is there and failing; saying
-- |   "nothing is answering" would be untrue.
data Failure
  = Unreachable
  | Refused String
  | Malformed String
  | Garbled Int

failureText :: Failure -> String
failureText = case _ of
  Unreachable -> "The API is not answering here."
  Refused why -> why
  Malformed why -> "The API's answer does not decode: " <> why
  Garbled status -> "Something answered at /api with status " <> show status <> ", but not in the API's words."

-- | Which backend is answering: the page says it, in the Lab's opening lines.
fetchBackend :: Aff (Either Failure Backend)
fetchBackend = answer backendCodec <$> AX.get ResponseFormat.string backendPath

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
    | down response.status -> Left Unreachable
    | otherwise -> do
        let StatusCode status = response.status
        json <- case jsonParser response.body of
          Left _ -> Left (if status >= 500 then Garbled status else Unreachable)
          Right json -> Right json
        -- `success` and `error` are read first: a refusal carries no `data`.
        verdict <- case CA.decode failureCodec json of
          Left _ -> Left (Garbled status)
          Right verdict -> Right verdict
        if not verdict.success then Left (Refused verdict.error)
        else case CA.decode (envelopeCodec "Answer" codec) json of
          Left err -> Left (Malformed (CA.printJsonDecodeError err))
          Right envelope -> Right envelope.data
  where
  -- The page's server saying the API behind it is not there.
  down (StatusCode code) = code == 502 || code == 503 || code == 504
