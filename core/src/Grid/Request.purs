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
import Data.Array (elem, filter, find, nub, null)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Number (isFinite)
import Data.Number as Number
import Data.String (joinWith)
import Data.Traversable (traverse_)
import Glassbox.Spec (ConfigId(..), Value(..))
import Grid.Api (Setting, SettingScope(..), protectionRequestCodec)
import Grid.Protection (Machines, ProtectionParameters, deviceSlots)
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
-- |   a config that machine declares, and a value of the kind of that
-- |   config's default; a number must be finite and not negative (every
-- |   number these machines are configured with is a threshold, a delay or a
-- |   count). A device setting for an under-voltage relay that the request
-- |   has switched off is refused: it would do nothing.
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
  unless (null unknown) (Left ("no such branch: " <> joinWith ", " (map (show <<< unwrap) unknown)))
  traverse_ (settingChecked machines caseData underVoltage) settings
  pure { forcedOut: named, loadFactor, underVoltage, settings }

settingChecked :: Machines -> CaseData -> Boolean -> Setting -> Either String Unit
settingChecked machines caseData underVoltage setting = do
  spec <- case setting.scope of
    EveryDeviceOf name -> case find (\m -> m.id == name) [ machines.overcurrent, machines.underVoltage ] of
      Just spec -> Right spec
      Nothing -> Left ("no machine " <> show name <> "; the machines are "
        <> show machines.overcurrent.id <> " and " <> show machines.underVoltage.id)
    OneDevice device -> case find (\slot -> slot.id == device) (deviceSlots machines caseData underVoltage) of
      Just slot -> Right slot.machine
      Nothing -> Left ("no device " <> show (unwrap device)
        <> (if underVoltage then "" else " (under-voltage relays are off in this request)"))
  declared <- case find (\c -> c.id == setting.config) spec.config of
    Just declared -> Right declared
    Nothing -> Left (spec.id <> " has no setting " <> show (unConfig setting.config)
      <> "; it has " <> joinWith ", " (map (\c -> unConfig c.id) spec.config))
  let what = spec.id <> " " <> unConfig setting.config
  case declared.default, setting.value of
    VNumber _, VNumber n
      | not (isFinite n) -> Left (what <> " must be a finite number")
      | n < 0.0 -> Left (what <> " must not be negative")
      | otherwise -> Right unit
    VBoolean _, VBoolean _ -> Right unit
    VString _, VString _ -> Right unit
    VNumber _, _ -> Left (what <> " is a number")
    VBoolean _, _ -> Left (what <> " is true or false")
    VString _, _ -> Left (what <> " is text")
  where
  unConfig (ConfigId c) = c
