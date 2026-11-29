-- | Entry point for the Python lowering: the HTTP surface, and nothing else.
-- |
-- | Every route is a thin arrangement of `Grid.*` calls over the pandapower
-- | solver, answered with the codec `Grid.Api` gives it. What a request may
-- | ask for is `Grid.Request`'s to say. If analysis starts appearing here it
-- | has escaped the core.
module Main where

import Prelude

import Data.Argonaut.Core (stringify)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Newtype (unwrap)
import Effect (Effect)
import Effect.Console (log)
import Grid.Api (contingencyPath, contingencyReportCodec, envelopeCodec, failure, failureCodec, loadFactorParam, metricsPath, networkMetricsCodec, networkPath, ok, simulatePath, cascadeReportCodec)
import Grid.Cascade (defaultConfig, simulate)
import Grid.Contingency (analyse)
import Grid.Metrics (metrics)
import Grid.Pandapower (solver)
import Grid.Request (loadFactorIn, simulateRequestIn)
import Grid.Scenarios (demoCase, demoLoadFactor, network)
import Grid.Severity (defaultLimits)
import Grid.Types (LoadFactor, networkStateCodec)
import Server.Env (envInt, envString)
import Server.Flask (Request, Response, body, createApp, get, post, queryParam, respond, serve, stopOnSignal)

main :: Effect Unit
main = do
  stopOnSignal

  -- Loopback unless told otherwise: the page is served by `serve.mjs`, which
  -- forwards /api to this process, so nothing off the machine needs it.
  host <- envString "GE_API_HOST" "127.0.0.1"
  port <- envInt "GE_API_PORT" 3033

  log "Grid Explorer: PureScript analysis, pandapower physics"
  log ("  demo: " <> unwrap demoCase <> " at load factor " <> show (unwrap demoLoadFactor))

  -- The case's elements do not change; they cross once, at start-up.
  caseData <- solver.describe demoCase

  app <- createApp "GridExplorer"

  get app "/" \_ ->
    pure $ respond 200 $ stringify $ CA.encode CA.string
      "Grid Explorer API: GET /api/network, /api/contingency, /api/metrics (?loadFactor=); POST /api/simulate"

  get app networkPath \req -> atLoadFactor req \lf -> do
    state <- network solver caseData lf
    pure (answer "NetworkResponse" networkStateCodec state)

  get app contingencyPath \req -> atLoadFactor req \lf -> do
    report <- analyse solver defaultLimits caseData lf
    pure (answer "ContingencyResponse" contingencyReportCodec report)

  get app metricsPath \req -> atLoadFactor req \lf -> do
    state <- network solver caseData lf
    pure (answer "MetricsResponse" networkMetricsCodec (metrics state))

  post app simulatePath \req ->
    case simulateRequestIn caseData demoLoadFactor (body req) of
      Left why -> pure (refuse why)
      Right request -> do
        report <- simulate solver defaultConfig caseData request.loadFactor request.failures
        pure (answer "SimulateResponse" cascadeReportCodec report)

  serve app host port

-- | 200, with the value in the envelope, printed by its codec.
answer :: forall a. String -> CA.JsonCodec a -> a -> Response
answer name codec value = respond 200 (stringify (CA.encode (envelopeCodec name codec) (ok value)))

-- | Run a handler at the request's load factor, or refuse the request.
atLoadFactor :: Request -> (LoadFactor -> Effect Response) -> Effect Response
atLoadFactor req handler =
  case loadFactorIn demoLoadFactor (queryParam req loadFactorParam) of
    Left why -> pure (refuse why)
    Right lf -> handler lf

-- | 400, with the reason.
refuse :: String -> Response
refuse why = respond 400 (stringify (CA.encode failureCodec (failure why)))
