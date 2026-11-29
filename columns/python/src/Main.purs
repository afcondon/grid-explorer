-- | Entry point for the Python lowering: the HTTP surface, and nothing else.
-- |
-- | Every route is a thin arrangement of `Grid.*` calls, answered at the type
-- | `Grid.Api` gives it. What a request may ask for is `Grid.Request`'s to
-- | say. If analysis starts appearing here it has escaped the core.
module Main where

import Prelude

import Data.Either (Either(..))
import Effect (Effect)
import Effect.Console (log)
import Grid.Api (ContingencyResponse, MetricsResponse, NetworkResponse, SimulateResponse, contingencyPath, failure, loadFactorParam, metricsPath, networkPath, ok, simulatePath)
import Grid.Cascade (defaultConfig, simulate)
import Grid.Contingency (analyse, candidateBranches)
import Grid.Metrics (metrics)
import Grid.Request (failuresIn, loadFactorIn)
import Grid.Severity (defaultLimits)
import Grid.Solver (baseSpec, solve)
import Server.Env (envInt, envString)
import Server.Flask (Request, Response, bodyIntArray, createApp, get, getWith, jsonify, jsonifyStatus, paramNumber, post, serve, stopOnSignal)

-- | pandapower's `case30`: the MATPOWER case, a modified IEEE 30-bus system.
-- | Unlike case14 it has real per-line thermal ratings, six distinct values
-- | rather than one placeholder. Without them no contingency can ever exceed
-- | a limit and the whole analysis reads green.
demoCase :: String
demoCase = "case30"

-- | The operating point a request gets when it names none.
demoLoadFactor :: Number
demoLoadFactor = 0.7

main :: Effect Unit
main = do
  stopOnSignal

  -- Loopback unless told otherwise: the page is served by `serve.mjs`, which
  -- forwards /api to this process, so nothing off the machine needs it.
  host <- envString "GE_API_HOST" "127.0.0.1"
  port <- envInt "GE_API_PORT" 3033

  log "Grid Explorer — PureScript analysis, pandapower physics"
  log ("  demo: " <> demoCase <> " at load factor " <> show demoLoadFactor)

  app <- createApp "GridExplorer"

  get app "/" do
    pure $ jsonify
      { message: "Grid Explorer API"
      , status: "running"
      , demoCase
      , demoLoadFactor
      , endpoints:
          [ "GET  /api/network?loadFactor=      solved network state"
          , "GET  /api/contingency?loadFactor=  N-1 analysis over every branch"
          , "GET  /api/metrics?loadFactor=      topology + loading metrics"
          , "POST /api/simulate                 cascading failure"
          ]
      }

  getWith app networkPath \req -> atLoadFactor req \lf -> do
    outcome <- solve (baseSpec demoCase lf)
    pure $ jsonify (ok outcome :: NetworkResponse)

  getWith app contingencyPath \req -> atLoadFactor req \lf -> do
    report <- analyse defaultLimits demoCase lf
    pure $ jsonify (ok report :: ContingencyResponse)

  getWith app metricsPath \req -> atLoadFactor req \lf -> do
    outcome <- solve (baseSpec demoCase lf)
    pure $ jsonify (ok (metrics outcome) :: MetricsResponse)

  post app simulatePath \req -> atLoadFactor req \lf -> do
    intact <- solve (baseSpec demoCase lf)
    let branches = map _.id (candidateBranches intact.lines)
    case failuresIn branches (bodyIntArray req "initialFailures") of
      Left why -> pure (refuse why)
      Right failures -> do
        report <- simulate defaultConfig demoCase lf failures
        pure $ jsonify (ok report :: SimulateResponse)

  serve app host port

-- | Run a handler at the request's load factor, or refuse the request.
atLoadFactor :: Request -> (Number -> Effect Response) -> Effect Response
atLoadFactor req handler =
  case loadFactorIn demoLoadFactor (paramNumber req loadFactorParam) of
    Left why -> pure (refuse why)
    Right lf -> handler lf

-- | 400, with the reason.
refuse :: String -> Response
refuse why = jsonifyStatus 400 (failure why)
