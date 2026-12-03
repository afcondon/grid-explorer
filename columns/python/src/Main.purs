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
import Data.String (joinWith)
import Effect (Effect)
import Effect.Console (log)
import Effect.Exception (throw)
import Grid.Api (Backend, backendCodec, backendPath, contingencyPath, overcurrentRelay, underVoltageShedding, contingencyReportCodec, envelopeCodec, failure, failureCodec, loadFactorParam, metricsPath, networkMetricsCodec, networkPath, ok, protectionPath, protectionReportCodec)
import Grid.Contingency (analyse)
import Grid.Metrics (metrics)
import Grid.Pandapower (solver)
import Grid.Protection (describeProblem, machinesFrom, machineFile, protect, ready)
import Grid.Request (loadFactorIn, protectionRequestIn)
import Grid.Scenarios (demoCase, demoLoadFactor, network)
import Grid.Severity (defaultLimits)
import Grid.Types (LoadFactor, networkStateCodec)
import Server.Env (envInt, envString)
import Server.Files (readTextFile)
import Server.Flask (Request, Response, body, createApp, get, post, queryParam, respond, serve, serveDirectory, stopOnSignal)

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

  -- The protection devices are data. A machine that does not decode, or a
  -- layout the host cannot run, stops the server: it does not start with
  -- relays that silently do nothing. Paths are relative to the repository
  -- root, where the server is started.
  machinesDirectory <- envString "GE_MACHINES_DIR" "devices/machines"
  overcurrent <- readTextFile (machinesDirectory <> "/" <> machineFile overcurrentRelay)
  underVoltage <- readTextFile (machinesDirectory <> "/" <> machineFile underVoltageShedding)
  machines <- case machinesFrom { overcurrent, underVoltage } of
    Left why -> throw why
    Right machines -> pure machines
  case ready machines caseData demoLoadFactor of
    Left why -> throw ("the protection layout cannot run: " <> why)
    Right _ -> log ("  protection: " <> unwrap overcurrentRelay <> ", " <> unwrap underVoltageShedding <> " from " <> machinesDirectory)

  app <- createApp "GridExplorer" maxBodyBytes

  -- The pages too, from this one process, when a directory of them is named
  -- (the ready-to-run bundles: README, "Run it without building it"); then
  -- `/` is the landing page. Otherwise `serve.mjs` serves them and `/` is
  -- the API's own.
  pages <- envString "GE_STATIC_DIR" ""
  if pages == "" then
    get app "/" \_ ->
      pure $ answer "IndexResponse" CA.string
        "Grid Explorer API: GET /api/network, /api/contingency, /api/metrics (?loadFactor=); POST /api/protection"
  else do
    serveDirectory app pages
    log ("  pages: " <> pages)

  get app backendPath \_ ->
    pure (answer "BackendResponse" backendCodec backend)

  get app networkPath \req -> atLoadFactor req \lf -> do
    state <- network solver caseData lf
    pure (answer "NetworkResponse" networkStateCodec state)

  get app contingencyPath \req -> atLoadFactor req \lf -> do
    report <- analyse solver defaultLimits caseData lf
    pure (answer "ContingencyResponse" contingencyReportCodec report)

  get app metricsPath \req -> atLoadFactor req \lf -> do
    state <- network solver caseData lf
    pure (answer "MetricsResponse" networkMetricsCodec (metrics state))

  post app protectionPath \req ->
    case protectionRequestIn machines caseData demoLoadFactor (body req) of
      Left why -> pure (refuse why)
      Right request -> protect solver machines caseData request >>= case _ of
        -- The request was checked; a layout that will not run is ours.
        Left problems -> pure (respond 500 (stringify (CA.encode failureCodec (failure (joinWith "; " (map describeProblem problems))))))
        Right report -> pure (answer "ProtectionResponse" protectionReportCodec report)

  serve app host port

-- | Which backend this is, for the page to say (`Grid.Api.backendPath`).
backend :: Backend
backend = { language: "Python", compiler: "Pythia", solver: "pandapower" }

-- | The longest request body the API reads. A protection request that names
-- | every branch of case30 and sets every config of both machines, on every
-- | device, is about 10 KB; 64 KB leaves room and stops a megabyte of zeros
-- | from holding one of the server's four threads for seconds.
maxBodyBytes :: Int
maxBodyBytes = 65536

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
