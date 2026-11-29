-- | What the API accepts, decided here and not in the HTTP binding.
-- |
-- | The binding hands over text: a query parameter if there is one, and the
-- | request body. Each function here answers either a value the analysis can
-- | use or the sentence to send back.
module Grid.Request
  ( loadFactorRange
  , loadFactorChecked
  , loadFactorIn
  , protectionRequestIn
  ) where

import Prelude

import Data.Argonaut.Parser (jsonParser)
import Data.Array (elem, filter, find, length, nub, null, take)
import Data.Array as Array
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Number (isFinite)
import Data.Number as Number
import Data.String (joinWith)
import Data.Traversable (traverse_)
import Glassbox.Spec (ConfigId(..), Value(..))
import Grid.Api (Setting, SettingScope(..), machineIdOf, protectionRequestCodec)
import Grid.Protection (Machines, ProtectionParameters, SettingKind(..), describeProblem, deviceSlots, maximumCount, maximumDurationMs, maximumPercent, orderProblems, ruleFor, showNumber, withinBounds)
import Grid.Solver (CaseData, branchElements, branchIdOf)
import Grid.Types (LoadFactor(..))

-- | Load factors the API will solve. The lower bound keeps the case a
-- | network with load on it; the upper is well past where case30 stops
-- | converging, which is itself an answer worth being able to ask for.
loadFactorRange :: { min :: Number, max :: Number }
loadFactorRange = { min: 0.1, max: 3.0 }

-- | `isFinite` is asked first and separately. A NaN would fail neither bound
-- | reliably: how `nan < x` answers depends on whether the comparison was
-- | inlined.
loadFactorChecked :: LoadFactor -> Either String LoadFactor
loadFactorChecked (LoadFactor factor)
  | not (isFinite factor) = Left "loadFactor must be a finite number"
  | factor < loadFactorRange.min || factor > loadFactorRange.max =
      Left ("loadFactor must be between " <> show loadFactorRange.min <> " and " <> show loadFactorRange.max)
  | otherwise = Right (LoadFactor factor)

-- | The load factor named by a query parameter, or the default when there
-- | is none. `Data.Number.fromString` reads as JavaScript's `parseFloat`
-- | does, and answers nothing for NaN or an infinity.
loadFactorIn :: LoadFactor -> Maybe String -> Either String LoadFactor
loadFactorIn fallback = case _ of
  Nothing -> Right fallback
  Just raw -> case Number.fromString raw of
    Nothing -> Left ("loadFactor must be a finite number, not " <> show raw)
    Just factor -> loadFactorChecked (LoadFactor factor)

-- | The body of a protection request, checked.
-- |
-- | - `forcedOut`: branches the case has, each counted once, in the order
-- |   first named. Empty is allowed: the intact network is a question too.
-- | - `loadFactor`: as for every endpoint.
-- | - `settings`: each names a machine the layout uses or a device it has,
-- |   a config that machine declares, and a value of the kind its rule says
-- |   (`Grid.Protection.settingRules`): a delay from 0 to an hour, a count
-- |   of 0 to 10 and whole, a threshold from 0 to 1000 %, or true or false.
-- |   The bounds keep every sum the simulation computes inside 32 bits
-- |   (`Grid.Protection.maximumDurationMs`). One scope and config may be
-- |   named once. A device setting for an under-voltage relay that the
-- |   request has switched off is refused: it would do nothing.
-- | - and then, with the settings applied over the defaults, every relay's
-- |   pick-up and drop-out must not cross (`Grid.Protection.configOrders`):
-- |   an overcurrent relay must pick up above the loading it drops out
-- |   below, an under-voltage relay below the voltage it drops out at.
protectionRequestIn :: Machines -> CaseData -> LoadFactor -> String -> Either String ProtectionParameters
protectionRequestIn machines caseData fallback body = do
  json <- case jsonParser body of
    Left _ -> Left "the request body is not JSON"
    Right json -> Right json
  request <- case CA.decode protectionRequestCodec json of
    Left err -> Left (CA.printJsonDecodeError err)
    Right request -> Right request
  loadFactor <- loadFactorChecked (maybe fallback identity request.loadFactor)
  let
    underVoltage = fromMaybe true request.underVoltage
    settings = fromMaybe [] request.settings
    known = map branchIdOf (branchElements caseData)
    named = nub request.forcedOut
    unknown = filter (\i -> not (elem i known)) named
  unless (null unknown) (Left ("no such branch: " <> listed (map (show <<< unwrap) unknown)))
  traverse_ (settingChecked machines caseData underVoltage) settings
  case find (\s -> length (filter (\t -> t.scope == s.scope && t.config == s.config) settings) > 1) settings of
    Just twice -> Left (scopeText twice.scope <> " " <> unConfig twice.config <> " is set more than once")
    Nothing -> Right unit
  let parameters = { forcedOut: named, loadFactor, underVoltage, settings }
  case orderProblems machines caseData parameters of
    [] -> Right parameters
    problems -> Left (crossed problems)
  where
  -- At most ten of a long list, so a refusal stays short.
  listed items = joinWith ", " (take 10 items) <> (if length items > 10 then " and " <> show (length items - 10) <> " more" else "")
  crossed problems = case Array.head problems of
    Just first -> describeProblem first
      <> (if length problems > 1 then " (and on " <> show (length problems - 1) <> " other devices)" else "")
      <> ": a relay's pick-up and drop-out must not cross, or it can rest closed past its pick-up"
    Nothing -> ""

scopeText :: SettingScope -> String
scopeText = case _ of
  EveryDeviceOf machine -> unwrap machine
  OneDevice device -> unwrap device

unConfig :: ConfigId -> String
unConfig (ConfigId c) = c

settingChecked :: Machines -> CaseData -> Boolean -> Setting -> Either String Unit
settingChecked machines caseData underVoltage setting = do
  spec <- case setting.scope of
    EveryDeviceOf name -> case find (\m -> machineIdOf m == name) [ machines.overcurrent, machines.underVoltage ] of
      Just spec -> Right spec
      Nothing -> Left ("no machine " <> show (unwrap name) <> "; the machines are "
        <> show machines.overcurrent.id <> " and " <> show machines.underVoltage.id)
    OneDevice device -> case find (\slot -> slot.id == device) (deviceSlots machines caseData underVoltage) of
      Just slot -> Right slot.machine
      Nothing -> Left ("no device " <> show (unwrap device)
        <> (if underVoltage then "" else " (under-voltage relays are off in this request)"))
  _ <- case find (\c -> c.id == setting.config) spec.config of
    Just declared -> Right declared
    Nothing -> Left (spec.id <> " has no setting " <> show (unConfig setting.config)
      <> "; it has " <> joinWith ", " (map (\c -> unConfig c.id) spec.config))
  let what = spec.id <> " " <> unConfig setting.config
  rule <- case ruleFor (machineIdOf spec) setting.config of
    Just rule -> Right rule
    Nothing -> Left (what <> " is not a setting the exhibit accepts")
  case rule.kind, setting.value of
    Switch, VBoolean _ -> Right unit
    Switch, _ -> Left (what <> " is true or false")
    _, VNumber n
      | not (isFinite n) -> Left (what <> " must be a finite number")
      | withinBounds rule.kind setting.value -> Right unit
      | otherwise -> Left (what <> " must be " <> boundsText rule.kind <> ", not " <> showNumber n)
    _, _ -> Left (what <> " is a number")

boundsText :: SettingKind -> String
boundsText = case _ of
  Duration -> "from 0 to " <> showNumber maximumDurationMs <> " ms (an hour)"
  Count -> "a whole number from 0 to " <> showNumber maximumCount
  Percent -> "from 0 to " <> showNumber maximumPercent <> " %"
  Switch -> "true or false"
