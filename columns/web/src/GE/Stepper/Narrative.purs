-- | One event of a protection run, in words: what happened, and why.
-- |
-- | For a device's move the why is read off the artifact and the run, and
-- | the guard is evaluated by Glassbox itself (`Glassbox.Run.evalGuard`), not
-- | by this page:
-- |
-- | - what set it off: the event, or the deadline that fell due (when it was
-- |   set and how long it ran);
-- | - which case of the rule held: each guard is evaluated on the world the
-- |   device saw (its configured world, and the facts the host supplies, from
-- |   the run's last solve), with the values written in, and the guards of
-- |   the cases before it that did not hold;
-- | - what entering the new state does (its commands, in the artifact's
-- |   words);
-- | - what it is now waiting for: the alarm the move set, as the run reports
-- |   it (`DeviceMoved.alarm`).
module GE.Stepper.Narrative
  ( Story
  , storyAt
  , possessive
  , subjectAt
  , deviceName
  , configuredWorld
  , shortLabel
  ) where

import Prelude

import Data.Array (filter, find, foldl, last, mapMaybe, slice, (!!))
import Data.Foldable (maximumBy)
import Data.Array as Array
import Data.Int (toNumber)
import Data.Int as Int
import Data.Map (Map)
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Number.Format (fixed, toStringWith)
import Data.String (Pattern(..), joinWith, split)
import Data.String as String
import Data.Tuple (Tuple(..))
import GE.Protection.Timeline (Moment, Run, formatTime, machineFor, toCome)
import Glassbox.Run (World, evalGuard, lookupConfig, lookupFact, setConfig, worldFrom)
import Glassbox.Spec (CmpOp(..), CommandId, ConfigId(..), EventId(..), Expr(..), FactId(..), Guard(..), Outcome(..), Spec, StateId, Value(..), deadlineFor, labelOfCommand, labelOfEvent, labelOfState, ruleFor)
import Grid.Api (DeviceLayout)
import Grid.Devices.Host (HostCommand(..), branchFacts, busFacts, commandFor)
import Grid.Devices.Types (Attachment(..), BranchId(..), BusId(..), Cause(..), DeviceId(..), Entry(..), Milliseconds(..), PendingAlarm)

-- | The event, as a headline and the reasons for it.
type Story = { headline :: String, reasons :: Array String }

-- | A name in the possessive, as the pages write it: pandapower's,
-- | PowerModels'.
possessive :: String -> String
possessive name = case String.stripSuffix (Pattern "s") name of
  Just _ -> name <> "'"
  Nothing -> name <> "'s"

-- | The words for the entry at the cursor, the solver whose recorded
-- | answers the run was replayed from named as given.
storyAt :: String -> Run -> Moment -> Story
storyAt solver run moment = case moment.entry of
  Nothing -> { headline: "Nothing has happened yet.", reasons: [] }
  Just entry -> case entry of
    DeviceMoved move -> deviceMoved run moment move
    DeviceRefused r ->
      { headline: deviceText run r.device <> " refuses " <> eventText run r.device r.event
      , reasons: []
      }
    BranchOpened r ->
      { headline: "Line " <> branchText r.branch <> " opens"
      , reasons: case r.cause of
          ByDisturbance -> [ "The disturbance: the line is taken out at time zero. Its relay did not act." ]
          ByDevice device -> [ deviceText run device <> " opened its breaker." ]
      }
    BranchClosed r ->
      { headline: "Line " <> branchText r.branch <> " closes"
      , reasons: case r.cause of
          ByDisturbance -> []
          ByDevice device -> [ deviceText run device <> " reclosed its breaker." ]
      }
    LoadShed r ->
      { headline: deviceText run r.device <> " sheds " <> megawatts r.megawatts <> " at bus " <> busText r.bus
      , reasons: [ "The whole load at the bus is disconnected, and it stays off: restoring it is an operator's job, which the model does not have." ]
      }
    BusesDeenergised r ->
      { headline: plural "Bus" "Buses" r.buses <> " lose" <> (if Array.length r.buses == 1 then "s" else "") <> " supply"
      , reasons: [ "No closed path is left to the external grid: " <> megawatts r.megawatts <> " of load lost." ]
      }
    BusesReenergised r ->
      { headline: plural "Bus" "Buses" r.buses <> " " <> (if Array.length r.buses == 1 then "is" else "are") <> " supplied again"
      , reasons: [ megawatts r.megawatts <> " of load back." ]
      }
    PowerFlowSolved r ->
      { headline: "The power flow is solved again"
      , reasons: case find (\f -> f.index == r.frame) run.answer.timeline.frames of
          Nothing -> []
          Just frame ->
            [ possessive solver <> " answer, recorded: " <> megawatts frame.servedMw <> " served, " <> megawatts frame.shedMw <> " shed, " <> megawatts frame.lostMw <> " lost." ]
              <> heaviest frame
              <> [ "Every relay is now told its line's loading or its bus's voltage." ]
      }
  where
  plural one many buses = (if Array.length buses == 1 then one else many) <> " " <> joinWith ", " (map busText buses)
  heaviest frame = case maximumBy (comparing _.loadingPercent) (filter (\b -> b.closed && b.energised) frame.branches) of
    Nothing -> []
    Just b -> [ "Heaviest line: " <> branchText b.branch <> " at " <> number1 b.loadingPercent <> " % of its rating." ]

type Move =
  { time :: Milliseconds
  , device :: DeviceId
  , from :: StateId
  , event :: EventId
  , to :: StateId
  , commands :: Array CommandId
  , alarm :: Maybe PendingAlarm
  }

deviceMoved :: Run -> Moment -> Move -> Story
deviceMoved run moment move = case layoutOf run move.device >>= \layout -> map (Tuple layout) (machineFor run layout) of
  Nothing -> { headline: deviceText run move.device <> " moves", reasons: [] }
  Just (Tuple layout spec) ->
    let
      world = (configuredWorld spec layout) { facts = factsSeen run moment layout }
      state = labelOfState spec
      bySchedule = maybe false (\d -> d.fires == move.event) (deadlineFor spec move.from)
      trigger
        | bySchedule = case previousMove run moment.cursor move.device of
            Just set | Just alarm <- set.alarm ->
              labelOfEvent spec move.event <> ": the deadline set at " <> formatTime set.time
                <> " on entering " <> shortLabel (state move.from) <> ", " <> formatTime (duration set.time alarm.due) <> " long, fell due."
            _ -> labelOfEvent spec move.event <> "."
        | otherwise = labelOfEvent spec move.event <> " (" <> eventId move.event <> ")."
      cases = maybe [] _.cases (ruleFor spec move.from move.event)
      held = Array.findIndex (\c -> maybe true (evalGuard world) c.when) cases
      chosen = held >>= \i -> cases !! i
      skipped = maybe [] (\i -> slice 0 i cases) held
      agrees = case chosen of
        Just c -> c.outcome == Move move.to
        Nothing -> false
      guardLines
        | not agrees = [ "It moves to " <> shortLabel (state move.to) <> "." ]
        | otherwise =
            map (\c -> "Did not hold: " <> maybe "" (guardWords world) c.when <> ".") (filter (\c -> c.when /= Nothing) skipped)
              <> case chosen >>= _.when of
                Just guard -> [ "Held: " <> guardWords world guard <> ", so it moves to " <> shortLabel (state move.to) <> "." ]
                Nothing
                  | Array.null skipped -> [ "No guard: on this event " <> shortLabel (state move.from) <> " always moves to " <> shortLabel (state move.to) <> "." ]
                  | otherwise -> [ "Otherwise it moves to " <> shortLabel (state move.to) <> "." ]
      commands = case move.commands of
        [] -> []
        cs -> [ "Entering " <> shortLabel (state move.to) <> ": " <> joinWith "; " (map (lowerFirst <<< labelOfCommand spec) cs) <> "." ]
      waiting = case move.alarm of
        Just alarm ->
          [ "Now waiting: " <> toCome (labelOfEvent spec alarm.fires) <> " at " <> formatTime alarm.due
              <> " (in " <> formatTime (duration move.time alarm.due) <> ")."
          ]
        Nothing
          | isFinal spec move.to -> [ shortLabel (state move.to) <> " is final: nothing moves it again." ]
          | otherwise -> [ "No deadline is running: it waits for the next solve." ]
    in
      { headline: deviceText run move.device <> ": " <> shortLabel (state move.from) <> " → " <> shortLabel (state move.to)
      , reasons: [ trigger ] <> guardLines <> commands <> waiting
      }
  where
  eventId (EventId e) = e
  isFinal spec id = maybe false _.final (find (\s -> s.id == id) spec.states)

-- | The device the entry at the cursor is about, or the last one before it
-- | that was about a device.
subjectAt :: Run -> Int -> Maybe DeviceId
subjectAt run cursor = last (mapMaybe subject (slice 0 (cursor + 1) run.answer.timeline.entries))
  where
  subject = case _ of
    DeviceMoved r -> Just r.device
    DeviceRefused r -> Just r.device
    LoadShed r -> Just r.device
    BranchOpened { cause: ByDevice d } -> Just d
    BranchClosed { cause: ByDevice d } -> Just d
    _ -> Nothing

-- | A device's configured world: the artifact's defaults, then the run's
-- | settings for it, as the simulation configures it.
configuredWorld :: Spec -> DeviceLayout -> World
configuredWorld spec layout = foldl (\world setting -> setConfig setting.config setting.value world) (worldFrom spec) layout.settings

-- | The facts the host supplied the device when it moved: from the run's
-- | last solve at or before the cursor (`Grid.Devices.Host`'s own fact rows),
-- | and its reclose count, from the commands its moves so far carried out.
factsSeen :: Run -> Moment -> DeviceLayout -> Map FactId Value
factsSeen run moment layout = case layout.attachment of
  OnBranch branch ->
    branchFacts
      { "loading-percent": maybe 0.0 _.loadingPercent (moment.frame >>= \f -> find (\b -> b.branch == branch) f.branches)
      , "reclose-attempts-used": recloseCount
      }
  OnBus bus ->
    let
      seen = moment.frame >>= \f -> find (\b -> b.bus == bus) f.buses
    in
      busFacts
        { "voltage-percent": 100.0 * maybe 0.0 _.voltagePu seen
        , "energised": maybe false _.energised seen
        }
  where
  earlier = slice 0 moment.cursor run.answer.timeline.entries
  recloseCount = foldl count 0 (mapMaybe ownCommands earlier)
  ownCommands = case _ of
    DeviceMoved r | r.device == layout.id -> Just r.commands
    _ -> Nothing
  count n commands = foldl (\acc c -> case commandFor layout.attachment c of
      Just CountRecloseAttempt -> acc + 1
      Just ResetRecloseCount -> 0
      _ -> acc) n commands

previousMove :: Run -> Int -> DeviceId -> Maybe Move
previousMove run cursor device = last (mapMaybe own (slice 0 cursor run.answer.timeline.entries))
  where
  own = case _ of
    DeviceMoved r | r.device == device -> Just r
    _ -> Nothing

-- | A guard with each value written in: `loading-percent 101.7 ≥ pickup-percent 100`.
guardWords :: World -> Guard -> String
guardWords world = case _ of
  Holds e -> exprWords e
  Not g -> "not " <> inner g
  And gs -> joinWith " and " (map inner gs)
  Or gs -> joinWith " or " (map inner gs)
  Cmp op l r -> exprWords l <> " " <> opWords op <> " " <> exprWords r
  where
  inner g = case g of
    And _ -> "(" <> guardWords world g <> ")"
    Or _ -> "(" <> guardWords world g <> ")"
    _ -> guardWords world g
  exprWords = case _ of
    Lit v -> valueWords v
    ConfigOf id@(ConfigId c) -> c <> " " <> maybe "?" valueWords (lookupConfig world id)
    FactOf id@(FactId f) -> f <> " " <> maybe "?" valueWords (lookupFact world id)
  opWords = case _ of
    OpEq -> "="
    OpNe -> "≠"
    OpLt -> "<"
    OpLe -> "≤"
    OpGt -> ">"
    OpGe -> "≥"

valueWords :: Value -> String
valueWords = case _ of
  VNumber n -> number1 n
  VBoolean b -> if b then "true" else "false"
  VString s -> show s

-- | A number as a person writes it: 100, 101.7.
number1 :: Number -> String
number1 n =
  let
    rounded = Int.round n
  in
    if toNumber rounded == n then show rounded else toStringWith (fixed 1) n

layoutOf :: Run -> DeviceId -> Maybe DeviceLayout
layoutOf run id = find (\d -> d.id == id) run.answer.devices

-- | A device by its id and what it sits on: "oc-39, on line 39".
deviceName :: DeviceLayout -> String
deviceName layout = unDevice layout.id <> case layout.attachment of
  OnBranch b -> ", on line " <> branchText b
  OnBus b -> ", at bus " <> busText b

deviceText :: Run -> DeviceId -> String
deviceText run id = maybe (unDevice id) deviceName (layoutOf run id)

eventText :: Run -> DeviceId -> EventId -> String
eventText run id event = case layoutOf run id >>= machineFor run of
  Just spec -> lowerFirst (labelOfEvent spec event)
  Nothing -> case event of
    EventId e -> e

unDevice :: DeviceId -> String
unDevice (DeviceId d) = d

branchText :: BranchId -> String
branchText (BranchId b) = show b

busText :: BusId -> String
busText (BusId b) = show b

duration :: Milliseconds -> Milliseconds -> Milliseconds
duration (Milliseconds from) (Milliseconds to) = Milliseconds (to - from)

megawatts :: Number -> String
megawatts mw = toStringWith (fixed 2) mw <> " MW"

lowerFirst :: String -> String
lowerFirst s = String.toLower (String.take 1 s) <> String.drop 1 s

-- | A state's label up to its first comma: "Picked up", not "Picked up,
-- | trip delay running". The page's convention, as the diagram's tags.
shortLabel :: String -> String
shortLabel label = fromMaybe label (Array.head (split (Pattern ",") label))

