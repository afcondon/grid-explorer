-- | Entry point for the Julia lowering: the HTTP surface, line for line the
-- | Python column's `Main` over another solver, and the checks' entry
-- | points.
-- |
-- |   julia main.jl                                    the API
-- |   julia main.jl replay <transcript> <machines>
-- |       every recorded scenario replayed against Python's solver answers,
-- |       requiring Python's answers as text (`check-julia-replay`)
-- |   julia main.jl record <machines> <out.json>
-- |       the same scenarios against PowerModels, written as a transcript
-- |   julia main.jl record-stepper <machines> <load factor> <data> <expected>
-- |       The Relays' runs at one load factor against PowerModels: the
-- |       recording the Julia page loads and every run's answer
-- |       (`check/record_stepper_julia.sh`)
-- |   julia main.jl stepper-load-factors
-- |       the load factors that takes, one a line
-- |   julia main.jl warm-up
-- |       one answer of each kind (`Check.Entry.warmUp`), from the
-- |       repository root
-- |
-- | Every route is a thin arrangement of `Grid.*` calls over the
-- | PowerModels solver, answered with the codec `Grid.Api` gives it. What a
-- | request may ask for is `Grid.Request`'s to say. If analysis starts
-- | appearing here it has escaped the core.
module Main where

import Prelude

import Data.Argonaut.Core (stringify)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Newtype (unwrap)
import Data.String (joinWith)
import Data.Array (find, index, length)
import Data.Foldable (traverse_)
import Data.Argonaut.Parser (jsonParser)
import Data.Maybe (Maybe(..))
import Data.String.CodeUnits (charAt, drop, take)
import Data.String.CodeUnits as CodeUnits
import Check.Entry (warmUp)
import Grid.Transcript (describeReplayFailure, recording, replaying, transcriptCodec)
import Effect (Effect)
import Effect.Console (log)
import Effect.Exception (throw)
import Grid.Api (Backend, backendCodec, backendPath, contingencyPath, overcurrentRelay, underVoltageShedding, contingencyReportCodec, envelopeCodec, failure, failureCodec, loadFactorParam, metricsPath, networkMetricsCodec, networkPath, ok, protectionPath, protectionReportCodec)
import Grid.Contingency (analyse)
import Grid.Metrics (metrics)
import Grid.PowerModels (makeSolver)
import Grid.Protection (Machines, describeProblem, machinesFrom, machineFile, protect, ready)
import Grid.Request (loadFactorIn, protectionRequestIn)
import Grid.Scenarios (answers, demoCase, demoLoadFactor, network)
import Grid.Severity (defaultLimits)
import Grid.Stepper (expectedCodec, loadFactorName, recordAt, recordingCodec, recordingFile, stepperLoadFactors)
import Grid.Types (LoadFactor, networkStateCodec)
import Server.Env (envInt, envString)
import Server.Files (readTextFile)
import Server.Http (Request, Response, body, createApp, get, post, queryParam, respond, serve, serveDirectory, stopOnSignal)

main :: Effect Unit
main = do
  args <- argv
  case index args 0 of
    Just "replay" -> replay args
    Just "record" -> record args
    Just "record-stepper" -> recordStepper args
    Just "stepper-load-factors" -> traverse_ (log <<< loadFactorName) stepperLoadFactors
    Just "warm-up" -> warmUp "." >>= \n -> log ("warm: " <> show n <> " characters of answers")
    _ -> api

api :: Effect Unit
api = do
  stopOnSignal

  -- Loopback unless told otherwise: the page is served by `serve.mjs`, which
  -- forwards /api to this process, so nothing off the machine needs it.
  host <- envString "GE_API_HOST" "127.0.0.1"
  port <- envInt "GE_API_PORT" 3033

  log "Grid Explorer: PureScript analysis, PowerModels.jl physics"

  -- The network, as pandapower has it (columns/julia/case/README).
  casesDirectory <- envString "GE_CASES_DIR" "columns/julia/case"
  solver <- makeSolver casesDirectory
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
backend = { language: "Julia", compiler: "Jurist", solver: "PowerModels.jl" }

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

foreign import argv :: Effect (Array String)
foreign import exitWith :: Int -> Effect Unit
foreign import writeText :: String -> String -> Effect Unit

-- | The machines, read as the API reads them.
machinesIn :: String -> Effect Machines
machinesIn directory = do
  overcurrent <- readTextFile (directory <> "/" <> machineFile overcurrentRelay)
  underVoltage <- readTextFile (directory <> "/" <> machineFile underVoltageShedding)
  case machinesFrom { overcurrent, underVoltage } of
    Left why -> throw why
    Right machines -> pure machines

-- | `Grid.Scenarios.answers` against PowerModels, written down as a
-- | transcript in the shape `check/record.py` writes.
record :: Array String -> Effect Unit
record args = case index args 1, index args 2 of
  Just machinesDirectory, Just out -> do
    machines <- machinesIn machinesDirectory
    casesDirectory <- envString "GE_CASES_DIR" "columns/julia/case"
    solver <- makeSolver casesDirectory
    recorder <- recording solver
    result <- answers machines recorder.solver
    calls <- recorder.calls
    writeText out (stringify (CA.encode transcriptCodec { calls, answers: result }))
    log ("recorded " <> show (length calls) <> " solver calls to " <> out)
  _, _ -> fail "usage: main.jl record <machines directory> <out.json>"

-- | The Relays' runs at one load factor (named as `Grid.Stepper.loadFactorName`
-- | names it) against PowerModels, as `check/record_stepper.py` records them
-- | against pandapower on Python: the recording the Julia page loads, and
-- | every run's answer for the check that replays them in JavaScript
-- | (`check/stepper-replay.mjs`). One load factor a process, so that
-- | `check/record_stepper_julia.sh` can run them side by side.
recordStepper :: Array String -> Effect Unit
recordStepper args = case index args 1, index args 2, index args 3, index args 4 of
  Just machinesDirectory, Just name, Just dataDirectory, Just expectedDirectory ->
    case find (\lf -> loadFactorName lf == name) stepperLoadFactors of
      Nothing -> fail ("not a load factor The Relays records: " <> name)
      Just loadFactor -> do
        machines <- machinesIn machinesDirectory
        casesDirectory <- envString "GE_CASES_DIR" "columns/julia/case"
        solver <- makeSolver casesDirectory
        recorded <- recordAt solver machines loadFactor
        let file = recordingFile loadFactor
        writeText (dataDirectory <> "/" <> file) (stringify (CA.encode recordingCodec recorded.recording))
        writeText (expectedDirectory <> "/" <> file) (stringify (CA.encode expectedCodec recorded.expected))
        log
          ( "recorded " <> file <> ": " <> show (length recorded.expected) <> " runs, "
              <> show (length recorded.recording.calls)
              <> " distinct solver calls"
          )
  _, _, _, _ -> fail "usage: main.jl record-stepper <machines directory> <load factor> <data directory> <expected directory>"

-- | The analysis on Julia against pandapower's answers recorded on Python:
-- | the same scenarios, compiled by purejl, with a solver that answers from
-- | the transcript, must give the same answers as text. A request the
-- | transcript does not hold fails too: the two runs asked different
-- | questions.
replay :: Array String -> Effect Unit
replay args = case index args 1, index args 2 of
  Just path, Just machinesDirectory -> do
    text <- readTextFile path
    machines <- machinesIn machinesDirectory
    case jsonParser text of
      Left why -> fail ("the transcript is not JSON: " <> why)
      Right json -> case CA.decode transcriptCodec json of
        Left err -> fail ("the transcript does not decode: " <> CA.printJsonDecodeError err)
        Right transcript -> case answers machines (replaying transcript.calls) of
          Left why -> fail (describeReplayFailure why)
          Right mine -> do
            let
              expected = stringify transcript.answers
              actual = stringify mine
            if actual == expected then
              log ("PASS  the analysis on Julia gives Python's answers, byte for byte ("
                <> show (length transcript.calls) <> " solver calls replayed, "
                <> show (CodeUnits.length expected) <> " characters of answers)")
            else do
              let at = firstDifference expected actual
              fail ("the answers differ from character " <> show at
                <> ":\n  python: " <> excerpt at expected <> "\n  julia:  " <> excerpt at actual)
  _, _ -> fail "usage: main.jl replay <transcript.json> <machines directory>"

fail :: String -> Effect Unit
fail why = do
  log ("FAIL  " <> why)
  exitWith 1

firstDifference :: String -> String -> Int
firstDifference a b = go 0
  where
  go i
    | i >= CodeUnits.length a || i >= CodeUnits.length b = i
    | charAt i a /= charAt i b = i
    | otherwise = go (i + 1)

excerpt :: Int -> String -> String
excerpt at s = take 160 (drop (max 0 (at - 40)) s)
