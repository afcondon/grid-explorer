-- | Entry point for the Python lowering: the HTTP surface, and nothing else.
-- |
-- | Every route is a thin arrangement of `Grid.*` calls, answered at the type
-- | `Grid.Api` gives it. If analysis starts appearing here it has escaped the
-- | core.
module Main where

import Prelude

import Effect (Effect)
import Effect.Console (log)
import Grid.Api (ContingencyResponse, MetricsResponse, NetworkResponse, SimulateResponse, contingencyPath, loadFactorParam, metricsPath, networkPath, ok, simulatePath)
import Grid.Cascade (defaultConfig, simulate)
import Grid.Contingency (analyse)
import Grid.Metrics (metrics)
import Grid.Severity (defaultLimits)
import Grid.Solver (baseSpec, solve)
import Server.Env (envInt, envString)
import Server.Flask (Request, createApp, get, getWith, jsonify, post, requestArrayInt, requestNumber, serve)

-- | The IEEE 30-bus case, which unlike case14 ships real per-line thermal
-- | ratings — six distinct values rather than one placeholder. Without them no
-- | contingency can ever exceed a limit and the whole analysis reads green.
demoCase :: String
demoCase = "case30"

-- | The demo operating point. case30 is comfortable at 0.7 and has a line over
-- | its rating by 1.0, so the knob has something to show on either side.
demoLoadFactor :: Number
demoLoadFactor = 0.7

main :: Effect Unit
main = do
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

  getWith app networkPath \req -> do
    outcome <- solve (baseSpec demoCase (loadFactorOf req))
    pure $ jsonify (ok outcome :: NetworkResponse)

  getWith app contingencyPath \req -> do
    report <- analyse defaultLimits demoCase (loadFactorOf req)
    pure $ jsonify (ok report :: ContingencyResponse)

  getWith app metricsPath \req -> do
    outcome <- solve (baseSpec demoCase (loadFactorOf req))
    pure $ jsonify (ok (metrics outcome) :: MetricsResponse)

  post app simulatePath \req -> do
    report <- simulate defaultConfig demoCase (loadFactorOf req) (requestArrayInt req "initialFailures")
    pure $ jsonify (ok report :: SimulateResponse)

  serve app host port

loadFactorOf :: Request -> Number
loadFactorOf req = requestNumber req loadFactorParam demoLoadFactor
