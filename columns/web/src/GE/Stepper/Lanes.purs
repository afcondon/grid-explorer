-- | The run as a timeline: one lane per device that moves, its states over
-- | time, the moves marked, and the moment on the cursor drawn across.
-- |
-- | Pure: a run and a cursor in, a HATS tree out. A lane's state tone comes
-- | from the artifact, not from this page: the machine's initial state is
-- | resting (drawn as a thin rule), a state with a deadline is waiting on it
-- | (light), a final state is done (dark), any other is mid-grey. So the
-- | same drawing serves any machine.
-- |
-- | Each lane carries `data-device`, each move `data-entry`; the page's one
-- | listener reads them, as it does on the diagram.
module GE.Stepper.Lanes
  ( Tone(..)
  , Span
  , Lane
  , lanesOf
  , lanesTree
  ) where

import Prelude

import Data.Array (filter, find, foldl, length, mapMaybe, mapWithIndex, nub, sortWith)
import Data.Array as Array
import Data.Int (toNumber)
import Data.Maybe (Maybe(..), maybe)
import Data.Number.Format (fixed, toStringWith)
import GE.Protection.Timeline (Moment, Run, machineFor)
import GE.Stepper.Narrative (deviceName, shortLabel)
import Glassbox.Spec (Spec, StateId, deadlineFor, labelOfState)
import Grid.Api (DeviceLayout)
import Grid.Devices.Types (DeviceId(..), Entry(..), Milliseconds(..), entryTime)
import Hylograph.Components.Legend (estimateTextWidth)
import Hylograph.HATS (Tree, elem, forEach, staticNum, staticStr)
import Hylograph.Internal.Element.Types (ElementType(..))

-- | How a state reads on a lane, from the artifact.
data Tone
  = Resting -- the machine's initial state
  | Waiting -- a state with a deadline
  | Done -- a final state
  | Other

derive instance eqTone :: Eq Tone

toneName :: Tone -> String
toneName = case _ of
  Resting -> "resting"
  Waiting -> "waiting"
  Done -> "done"
  Other -> "other"

toneOf :: Spec -> StateId -> Tone
toneOf spec state
  | state == spec.initial = Resting
  | maybe false _.final (find (\s -> s.id == state) spec.states) = Done
  | deadlineFor spec state /= Nothing = Waiting
  | otherwise = Other

-- | A state held from one time to another.
type Span = { from :: Int, to :: Int, label :: String, tone :: Tone }

type Lane =
  { device :: DeviceLayout
  , spans :: Array Span
  , moves :: Array { entry :: Int, time :: Int }
  }

-- | The devices that move in a run, in the order they first move, each with
-- | its states over the run, up to `until`.
lanesOf :: Run -> Int -> Array Lane
lanesOf run until = mapMaybe lane (sortWith firstMove moving)
  where
  indexed = mapWithIndex (\entry e -> { entry, e }) run.answer.timeline.entries
  movesOf id = indexed # mapMaybe \{ entry, e } -> case e of
    DeviceMoved r | r.device == id -> Just { entry, time: ms r.time, to: r.to }
    _ -> Nothing
  moving = nub (indexed # mapMaybe \{ e } -> case e of
    DeviceMoved r -> Just r.device
    _ -> Nothing)
  firstMove id = maybe 0 _.entry (Array.head (movesOf id))

  lane id = do
    device <- find (\d -> d.id == id) run.answer.devices
    spec <- machineFor run device
    let
      moves = movesOf id
      starts = [ { time: 0, state: spec.initial } ] <> map (\m -> { time: m.time, state: m.to }) moves
      ends = map _.time moves <> [ until ]
      spans = Array.zipWith
        (\start end -> { from: start.time, to: end, label: shortLabel (labelOfState spec start.state), tone: toneOf spec start.state })
        starts
        ends
    pure { device, spans, moves: map (\m -> { entry: m.entry, time: m.time }) moves }

ms :: Milliseconds -> Int
ms (Milliseconds t) = t

-- | The drawing, `width` CSS pixels wide: the page measures its box and
-- | draws at that size, so the text is the size the stylesheet says at
-- | every width. `selected` is the device whose lane is marked; the moment
-- | is the cursor's.
lanesTree :: { run :: Run, lanes :: Array Lane, until :: Int, moment :: Moment, selected :: Maybe DeviceId, width :: Number } -> Tree
lanesTree { run, lanes, until, moment, selected, width } =
  elem SVG
    [ staticStr "viewBox" ("0 0 " <> show width <> " " <> show height)
    , staticNum "width" width
    , staticNum "height" height
    , staticStr "class" "st-lanes"
    , staticStr "role" "img"
    , staticStr "aria-label" "The run over time: one lane per device that moves"
    ]
    [ elem Group [ staticStr "class" "st-axis" ] (axis <> [ elem Line [ staticNum "x1" plotLeft, staticNum "y1" axisBottom, staticNum "x2" plotRight, staticNum "y2" axisBottom, staticStr "class" "st-axis-rule" ] [] ])
    , elem Group [ staticStr "class" "st-lane-rows" ]
        [ forEach "lanes" Group (mapWithIndex (\i l -> { i, l }) lanes) (\r -> unDevice r.l.device.id) laneGroup ]
    , elem Rect [ staticNum "x" (xOf now), staticNum "y" (axisBottom + 1.0), staticNum "width" (max 0.0 (plotRight - xOf now)), staticNum "height" (height - axisBottom - 1.0), staticStr "class" "st-future" ] []
    , elem Line [ staticNum "x1" (xOf now), staticNum "y1" (axisBottom - 6.0), staticNum "x2" (xOf now), staticNum "y2" height, staticStr "class" "st-cursor" ] []
    , elem Group [ staticStr "class" "st-current-move" ] currentMark
    ]
  where
  -- On a narrow screen a lane is named by its device's id alone.
  narrow = width < 560.0
  labelWidth = if narrow then 58.0 else 150.0
  plotLeft = labelWidth + 8.0
  plotRight = width - 16.0
  axisBottom = 28.0
  laneTop = axisBottom + 8.0
  laneHeight = 26.0
  lanePitch = 34.0
  height = laneTop + lanePitch * toNumber (max 1 (length lanes)) + 4.0
  now = ms moment.time

  -- The run's end, with room after it so a final state shows.
  span = toNumber until
  xOf t = plotLeft + (plotRight - plotLeft) * toNumber t / span
  laneY i = laneTop + lanePitch * toNumber i

  -- Each instant that has an event, labelled where there is room.
  instantTimes = nub (map (ms <<< entryTime) run.answer.timeline.entries)
  axis = (foldl place { lastX: -100.0, marks: [] } instantTimes).marks
  place acc t =
    let
      x = xOf t
      labelled = x - acc.lastX >= 44.0
      tick = elem Line [ staticNum "x1" x, staticNum "y1" (axisBottom - 5.0), staticNum "x2" x, staticNum "y2" axisBottom, staticStr "class" "st-tick" ] []
      label = elem Text [ staticNum "x" x, staticNum "y" (axisBottom - 9.0), staticStr "text-anchor" "middle", staticStr "class" "st-tick-label", staticStr "textContent" (seconds t) ] []
    in
      { lastX: if labelled then x else acc.lastX, marks: acc.marks <> [ tick ] <> (if labelled then [ label ] else []) }

  laneGroup { i, l } =
    let
      y = laneY i
      isSelected = selected == Just l.device.id
    in
      elem Group
        ( [ staticStr "class" ("st-lane" <> if isSelected then " st-lane--selected" else "")
          , staticStr "data-device" (unDevice l.device.id)
          ]
        )
        ( [ elem Rect [ staticNum "x" 0.0, staticNum "y" (y - 3.0), staticNum "width" width, staticNum "height" (laneHeight + 6.0), staticStr "class" "st-lane-hit" ] []
          , elem Text [ staticNum "x" 4.0, staticNum "y" (y + laneHeight / 2.0), staticStr "dominant-baseline" "central", staticStr "class" "st-lane-label", staticStr "textContent" (if narrow then unDevice l.device.id else deviceName l.device) ] []
          ]
            <> map (spanMark y) (filter (\s -> s.to > s.from) l.spans)
            <> map (moveMark y) l.moves
        )

  spanMark y s =
    let
      x0 = xOf s.from
      x1 = xOf s.to
      w = x1 - x0
      fits = w >= estimateTextWidth 12.0 s.label + 12.0
    in
      elem Group [ staticStr "class" ("st-span st-span--" <> toneName s.tone) ]
        ( ( case s.tone of
              Resting -> [ elem Line [ staticNum "x1" x0, staticNum "y1" (y + laneHeight / 2.0), staticNum "x2" x1, staticNum "y2" (y + laneHeight / 2.0), staticStr "class" "st-span-rule" ] [] ]
              _ -> [ elem Rect [ staticNum "x" x0, staticNum "y" y, staticNum "width" w, staticNum "height" laneHeight, staticStr "class" "st-span-bar" ] [] ]
          )
            <>
              ( if fits && s.tone /= Resting then
                  [ elem Text [ staticNum "x" (x0 + 5.0), staticNum "y" (y + laneHeight / 2.0), staticStr "dominant-baseline" "central", staticStr "class" "st-span-label", staticStr "textContent" s.label ] [] ]
                else []
              )
        )

  moveMark y m =
    elem Line
      [ staticNum "x1" (xOf m.time)
      , staticNum "y1" (y - 2.0)
      , staticNum "x2" (xOf m.time)
      , staticNum "y2" (y + laneHeight + 2.0)
      , staticStr "class" "st-move"
      , staticStr "data-entry" (show m.entry)
      ]
      []

  -- The move the cursor is on, ringed on its lane.
  currentMark = case moment.entry of
    Just (DeviceMoved r) -> case Array.findIndex (\l -> l.device.id == r.device) lanes of
      Just i ->
        [ elem Circle [ staticNum "cx" (xOf (ms r.time)), staticNum "cy" (laneY i + laneHeight / 2.0), staticNum "r" 6.0, staticStr "class" "st-current-ring" ] [] ]
      Nothing -> []
    _ -> []

seconds :: Int -> String
seconds t =
  let
    s = toNumber t / 1000.0
  in
    (if toNumber (t / 1000) == s then show (t / 1000) else toStringWith (fixed 1) s) <> " s"

unDevice :: DeviceId -> String
unDevice (DeviceId d) = d
