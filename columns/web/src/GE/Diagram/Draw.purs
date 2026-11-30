-- | The single-line diagram and its legend, as HATS trees.
-- |
-- | Pure: a `Scene` in, a `Tree` out. Every encoding was decided in
-- | `GE.Diagram.Scene`; this module only places marks. There are no event
-- | handlers here either: each mark carries its id in a `data-` attribute,
-- | and the page's one listener on the diagram's box reads it
-- | (`GE.Component.App`), so the selection lives in Halogen and nowhere else.
-- |
-- | A redraw re-renders the whole tree (`Hylograph.HATS.InterpreterTick.
-- | rerender`): an element of another kind at a position is replaced, and an
-- | attribute a redraw no longer names is removed, so each mark is drawn with
-- | only what it has. The branches, buses and device tags are keyed joins, so
-- | a mark keeps its element from one redraw to the next.
module GE.Diagram.Draw
  ( diagramTree
  , LegendMode(..)
  , Legend
  , legendTrees
  ) where

import Prelude

import Data.Array (any, filter, find, foldl, mapMaybe)
import Data.Array.NonEmpty as NonEmptyArray
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Number (abs, sqrt)
import Data.Number.Format (fixed, toStringWith)
import GE.Diagram.Encoding (VoltageState(..), deadColour, ink, loadingColour, loadingStops, mutedInk, openColour, severityWidth, unratedWidth, voltageColour, voltageDomain, voltageStateLabel)
import Grid.Severity (defaultLimits)
import GE.Diagram.Layout (Point, Side(..), diagramHeight, diagramWidth, zoneLabel, zoneRegions)
import GE.Diagram.Scene (BranchMark, BusMark, Emphasis(..), LinePattern(..), LoadMark(..), Scene, Source(..), emphasisLabel, linePatternLabel)
import Grid.Types (Severity(..)) as Grid
import Hylograph.Components.Legend (LineStyle(..), Ramp, SwatchShape(..), estimateTextWidth, rampConfig, rampLegend)
import Hylograph.Components.Legend as Legend
import Hylograph.Components.Theme (Theme, defaultTheme)
import Hylograph.HATS (Attr, Tree, elem, forEach, staticNum, staticStr)
import Hylograph.Internal.Element.Types (ElementType(..))
import Hylograph.Scale as Scale

-- =============================================================================
-- Small helpers
-- =============================================================================

str :: String -> String -> Attr
str = staticStr

num :: String -> Number -> Attr
num = staticNum

text :: Array Attr -> String -> Tree
text attrs content = elem Text (attrs <> [ str "textContent" content ]) []

numberText :: Int -> Number -> String
numberText digits = toStringWith (fixed digits)

-- =============================================================================
-- The diagram
-- =============================================================================

diagramTree :: String -> Scene -> Tree
diagramTree caption scene =
  elem SVG
    [ str "viewBox" ("0 0 " <> show diagramWidth <> " " <> show diagramHeight)
    , str "preserveAspectRatio" "xMidYMid meet"
    , str "class" "ge-diagram"
    , str "role" "img"
    , str "aria-label" caption
    ]
    [ elem Group [ str "class" "ge-zones" ] (map zone zoneRegions)
    , elem Group [ str "class" "ge-halos" ]
        [ forEach "halos" Line (filter (\b -> b.pattern == Closed && (b.emphasis == Focused || b.emphasis == Affected)) scene.branches)
            (\b -> show (unwrap b.id))
            halo
        ]
    , elem Group [ str "class" "ge-branches" ]
        [ forEach "branches" Group scene.branches (\b -> show (unwrap b.id)) branchMark ]
    , elem Group [ str "class" "ge-buses" ]
        [ forEach "buses" Group scene.buses (\b -> show (unwrap b.id)) busMark ]
    , elem Group [ str "class" "ge-tags" ]
        [ forEach "tags" Group (placeTags scene) _.key tagMark ]
    ]
  where
  zone region =
    elem Group []
      [ elem Rect
          [ num "x" region.x
          , num "y" region.y
          , num "width" region.width
          , num "height" region.height
          , str "class" "ge-zone"
          ]
          []
      , text [ num "x" (region.x + 12.0), num "y" (region.y + region.height - 12.0), str "class" "ge-zone-label" ] (zoneLabel region.zone)
      ]

halo :: BranchMark -> Tree
halo b =
  elem Line
    [ num "x1" b.from.x
    , num "y1" b.from.y
    , num "x2" b.to.x
    , num "y2" b.to.y
    , str "class" ("ge-halo ge-halo--" <> emphasisLabel b.emphasis)
    , num "stroke-width" (b.width + (if b.emphasis == Focused then 10.0 else 7.0))
    ]
    []

-- | One branch: a wide invisible line to point at, the line itself, its id,
-- | an open breaker's glyph and a device's tag.
-- |
-- | Only a closed line carries a weight or a halo. An open line, or one with
-- | no source, is thin and broken whatever its N-1 weight, as the legend
-- | draws "open" and "no source": a wide pale band would read as a line
-- | carrying something. Focus on one darkens its dashes instead.
branchMark :: BranchMark -> Tree
branchMark b =
  elem Group
    [ str "class" ("ge-branch ge-branch--" <> emphasisLabel b.emphasis)
    , str "data-branch" (show (unwrap b.id))
    , str "data-pattern" (linePatternLabel b.pattern)
    , str "data-loading" (maybe "none" (numberText 1) b.loadingPercent)
    , str "data-emphasis" (emphasisLabel b.emphasis)
    , str "data-tag" (fromMaybe "" b.tag)
    ]
    ( [ segment [ str "class" "ge-hit", str "stroke" "transparent", num "stroke-width" 16.0 ]
      , segment
          ( [ str "class" "ge-line"
          , str "stroke" (case b.pattern of
              Closed -> b.colour
              Open -> if marked then ink else openColour
              Dead -> if marked then ink else deadColour)
          , num "stroke-width" (case b.pattern of
              Closed -> b.width
              _ -> if marked then 2.5 else 2.0)
          , str "stroke-linecap" (if b.pattern == Dead then "round" else "butt")
          ]
              <> case b.pattern of
                Closed -> []
                Open -> [ str "stroke-dasharray" "7 5" ]
                Dead -> [ str "stroke-dasharray" "1.5 4" ]
          )
      , text
          [ num "x" (middle.x + normal.x * 11.0)
          , num "y" (middle.y + normal.y * 11.0 + 3.5)
          , str "class" "ge-line-id"
          , str "text-anchor" "middle"
          ]
          (show (unwrap b.id))
      ]
        <> openBreaker
    )
  where
  marked = b.emphasis == Focused || b.emphasis == Affected
  segment attrs = elem Line ([ num "x1" b.from.x, num "y1" b.from.y, num "x2" b.to.x, num "y2" b.to.y ] <> attrs) []
  dx = b.to.x - b.from.x
  dy = b.to.y - b.from.y
  len = max 1.0 (sqrt (dx * dx + dy * dy))
  middle = { x: b.from.x + dx / 2.0, y: b.from.y + dy / 2.0 }
  -- The side of the line its id goes on: up, or left for a vertical line.
  normal =
    let
      nx = dy / len
      ny = negate dx / len
    in
      if ny > 0.0 || (ny == 0.0 && nx > 0.0) then { x: negate nx, y: negate ny } else { x: nx, y: ny }
  at fraction = { x: b.from.x + dx * fraction, y: b.from.y + dy * fraction }

  openBreaker = case b.pattern of
    Open ->
      let
        p = at 0.22
      in
        [ elem Rect [ num "x" (p.x - 5.5), num "y" (p.y - 5.5), num "width" 11.0, num "height" 11.0, str "class" "ge-breaker-open" ] [] ]
    _ -> []

-- | About how wide a run of bold text is, at a font size: the legend's own
-- | estimate (`Hylograph.Components.Legend.estimateTextWidth`, for regular
-- | weight), a tenth wider for bold.
boldTextWidth :: Number -> String -> Number
boldTextWidth fontSize words = 1.1 * estimateTextWidth fontSize words

-- =============================================================================
-- Device tags: one layer above everything, placed so that none overlap
-- =============================================================================

type PlacedTag = { key :: String, at :: Point, width :: Number, words :: String }

tagHeight :: Number
tagHeight = 20.0

-- | Where each device's words go. A line's tag starts beside the middle of
-- | the line, a bus's above its bar; in a busy run two can land on one spot,
-- | so each is moved up or down, a step at a time, until it overlaps none
-- | placed before it. Lines come first, in id order, then buses.
placeTags :: Scene -> Array PlacedTag
placeTags scene = foldl place [] (branchTags <> busTags)
  where
  branchTags = scene.branches # mapMaybe \b -> b.tag <#> \words ->
    let
      dx = b.to.x - b.from.x
      dy = b.to.y - b.from.y
      len = max 1.0 (sqrt (dx * dx + dy * dy))
      nx = dy / len
      ny = negate dx / len
      normal = if ny > 0.0 || (ny == 0.0 && nx > 0.0) then { x: negate nx, y: negate ny } else { x: nx, y: ny }
      middle = { x: b.from.x + dx / 2.0, y: b.from.y + dy / 2.0 }
    in
      { key: "branch-" <> show (unwrap b.id), at: { x: middle.x - normal.x * 16.0, y: middle.y - normal.y * 16.0 }, words }
  busTags = scene.buses # mapMaybe \b -> b.tag <#> \words ->
    { key: "bus-" <> show (unwrap b.id), at: { x: b.placement.at.x, y: b.placement.at.y - 46.0 }, words }

  place placed wanted =
    let
      width = boldTextWidth 14.0 wanted.words + 12.0
      candidates = map (\offset -> wanted.at { y = wanted.at.y + offset }) [ 0.0, 24.0, -24.0, 48.0, -48.0, 72.0, -72.0, 96.0, -96.0 ]
      clear point = not (any (overlaps { at: point, width }) placed)
      chosen = fromMaybe wanted.at (find clear candidates)
    in
      placed <> [ { key: wanted.key, at: chosen, width, words: wanted.words } ]

  overlaps a b =
    abs (a.at.x - b.at.x) < (a.width + b.width) / 2.0 + 2.0
      && abs (a.at.y - b.at.y) < tagHeight + 2.0

-- | A device's words on a white box, so a line under it does not cut them.
tagMark :: PlacedTag -> Tree
tagMark tag =
  elem Group [ str "class" "ge-device-tag", str "data-tag-for" tag.key ]
    [ elem Rect [ num "x" (tag.at.x - tag.width / 2.0), num "y" (tag.at.y - 10.5), num "width" tag.width, num "height" tagHeight, num "rx" 2.0, str "class" "ge-tag-box" ] []
    , text [ num "x" tag.at.x, num "y" (tag.at.y + 4.5), str "text-anchor" "middle", str "class" "ge-tag" ] tag.words
    ]

-- | One bus: its bar, coloured by voltage (hollow when de-energised), its id,
-- | its source and its load, and a device's tag.
busMark :: BusMark -> Tree
busMark b =
  elem Group
    [ str "class" ("ge-bus ge-bus--" <> emphasisLabel b.emphasis)
    , str "data-bus" (show (unwrap b.id))
    , str "data-voltage" (maybe "none" (numberText 4) b.voltagePu)
    , str "data-voltage-state" (maybe "none" voltageStateLabel b.voltageState)
    , str "data-emphasis" (emphasisLabel b.emphasis)
    , str "data-load" (maybe "none" loadLabel b.load)
    , str "data-tag" (fromMaybe "" b.tag)
    ]
    ( focusRing
        <> source
        <> load
        <>
          [ elem Rect
              [ num "x" (at.x - 23.0)
              , num "y" (at.y - 4.5)
              , num "width" 46.0
              , num "height" 9.0
              , str "fill" (fromMaybe "#ffffff" b.fill)
              , str "class" (if b.fill == Nothing then "ge-busbar ge-busbar--dead" else "ge-busbar")
              ]
              []
          ]
        -- The state, apart from the fill (`GE.Diagram.Encoding.voltageState`):
        -- a heavy outline below the warning limit, and a ring around it as
        -- well below the critical one.
        <> (if underWarning then [ elem Rect [ num "x" (at.x - 23.0), num "y" (at.y - 4.5), num "width" 46.0, num "height" 9.0, str "class" "ge-limit-outline" ] [] ] else [])
        <> (if underCritical then [ elem Rect [ num "x" (at.x - 27.5), num "y" (at.y - 9.0), num "width" 55.0, num "height" 18.0, str "class" "ge-limit-ring" ] [] ] else [])
        <> [ label ]
    )
  where
  at = b.placement.at
  underWarning = b.voltageState == Just BelowWarning || b.voltageState == Just BelowCritical
  underCritical = b.voltageState == Just BelowCritical
  loadLabel = case _ of
    Served -> "served"
    Shed -> "shed"
    Lost -> "lost"

  focusRing = case b.emphasis of
    Focused -> [ elem Rect [ num "x" (at.x - 30.0), num "y" (at.y - 11.0), num "width" 60.0, num "height" 22.0, num "rx" 4.0, str "class" "ge-bus-halo ge-bus-halo--focused" ] [] ]
    Affected -> [ elem Rect [ num "x" (at.x - 30.0), num "y" (at.y - 11.0), num "width" 60.0, num "height" 22.0, num "rx" 4.0, str "class" "ge-bus-halo ge-bus-halo--affected" ] [] ]
    _ -> []

  label =
    let
      place = case b.placement.label of
        LeftOf -> { x: at.x - 30.0, y: at.y + 4.5, anchor: "end" }
        RightOf -> { x: at.x + 30.0, y: at.y + 4.5, anchor: "start" }
        Above -> { x: at.x + 14.0, y: at.y - 11.0, anchor: "middle" }
        Below -> { x: at.x - 14.0, y: at.y + 22.0, anchor: "end" }
    in
      text [ num "x" place.x, num "y" place.y, str "text-anchor" place.anchor, str "class" "ge-bus-id" ] (show (unwrap b.id))

  -- Where a symbol leaves the bar, and the way it points.
  leaving anchor = case anchor.side of
    Above -> { base: { x: at.x + anchor.along, y: at.y - 4.5 }, dir: { x: 0.0, y: -1.0 } }
    Below -> { base: { x: at.x + anchor.along, y: at.y + 4.5 }, dir: { x: 0.0, y: 1.0 } }
    LeftOf -> { base: { x: at.x - 23.0, y: at.y + anchor.along }, dir: { x: -1.0, y: 0.0 } }
    RightOf -> { base: { x: at.x + 23.0, y: at.y + anchor.along }, dir: { x: 1.0, y: 0.0 } }
  along from dir distance = { x: from.x + dir.x * distance, y: from.y + dir.y * distance }

  source = case b.source of
    Nothing -> []
    Just kind ->
      let
        { base, dir } = leaving b.placement.source
        end = along base dir 14.0
        p = along base dir 22.0
        stub = elem Line [ num "x1" base.x, num "y1" base.y, num "x2" end.x, num "y2" end.y, str "class" "ge-stub" ] []
      in
        case kind of
          Generator ->
            [ stub
            , elem Circle [ num "cx" p.x, num "cy" p.y, num "r" 8.0, str "class" "ge-generator" ] []
            , elem Path [ str "d" ("M " <> show (p.x - 4.5) <> " " <> show p.y <> " q 2.25 -4 4.5 0 t 4.5 0"), str "class" "ge-generator-wave" ] []
            ]
          ExternalGrid ->
            [ stub
            , elem Rect [ num "x" (p.x - 8.0), num "y" (p.y - 8.0), num "width" 16.0, num "height" 16.0, str "class" "ge-ext-grid" ] []
            , elem Path
                [ str "d" ("M " <> show (p.x - 8.0) <> " " <> show (p.y - 8.0) <> " l 16 16 M " <> show (p.x + 8.0) <> " " <> show (p.y - 8.0) <> " l -16 16")
                , str "class" "ge-ext-grid-cross"
                ]
                []
            ]

  load = case b.load of
    Nothing -> []
    Just state ->
      let
        { base, dir } = leaving b.placement.load
        neck = along base dir 12.0
        tip = along base dir 21.0
        across = { x: negate dir.y, y: dir.x }
        wingA = along neck across 5.0
        wingB = along neck across (-5.0)
        point q = show q.x <> " " <> show q.y
        kind = case state of
          Served -> "ge-load"
          Shed -> "ge-load ge-load--shed"
          Lost -> "ge-load ge-load--lost"
      in
        [ elem Line [ num "x1" base.x, num "y1" base.y, num "x2" neck.x, num "y2" neck.y, str "class" (kind <> " ge-load-stem") ] []
        , elem Path [ str "d" ("M " <> point wingA <> " L " <> point wingB <> " L " <> point tip <> " Z"), str "class" (kind <> " ge-load-head") ] []
        ]


-- =============================================================================
-- The legend: drawn below the diagram, never on it
-- =============================================================================

-- | Five small drawings, each at its own size in CSS pixels (no `viewBox`
-- | scaling), so the legend's text is the size the theme says at every
-- | window width. The page lays them out in a row that wraps.
-- |
-- | The two ramps and the line swatches are `Hylograph.Components.Legend`'s
-- | (`rampLegend`, `legend` with `SwatchStroke`); each is placed under its
-- | title in a drawing of the page's. The voltage ramp also carries the
-- | shedding relay's pick-up, which is an annotation of this page's and is
-- | drawn here in the ramp's own geometry.
data LegendMode = AnalysisLegend | ProtectionLegend

derive instance eqLegendMode :: Eq LegendMode

type Legend =
  { loading :: Tree
  , lines :: Tree
  , voltage :: Tree
  , limits :: Tree
  , symbols :: Tree
  }

-- | The legend's type: the page's sans-serif, 13 px, in the page's second
-- | ink. The library draws its labels with the theme's attributes, so the
-- | stylesheet's legend rules do not reach them.
legendTheme :: Theme
legendTheme = defaultTheme
  { fontFamily = "\"Helvetica Neue\", Helvetica, Arial, system-ui, sans-serif"
  , axisFontSize = 13.0
  , axisTextColor = "#4a4f57"
  , axisColor = mutedInk
  }

-- | Room left of a ramp and right of it, so that the labels of its end
-- | ticks, centred on them, are inside the drawing.
inset :: Number
inset = 16.0

-- | Where a library drawing starts below its title.
belowTitle :: Number
belowTitle = 18.0

-- | A ramp `barWidth` wide, inset on both sides, as `rampLegend` lays it out.
rampOf :: Number -> Ramp -> Tree
rampOf barWidth ramp =
  rampLegend
    { config: rampConfig
        { layout = { width: barWidth + 2.0 * inset, height: 44.0, margin: { top: 4.0, right: inset, bottom: 4.0, left: inset } } }
    , ramp
    , theme: legendTheme
    }

-- | The legend for a mode. `shedAt` is the under-voltage relay's pick-up in
-- | per unit, when the page knows it (from the artifact, or the run's
-- | setting), marked on the voltage ramp beside N-1's two limits.
legendTrees :: LegendMode -> Maybe Number -> Legend
legendTrees mode shedAt =
  { loading:
      part "Line colour: loading, % of rating" (loadingWidth + 2.0 * inset)
        [ placed
            ( rampOf loadingWidth
                { gradientId: "ge-loading-ramp"
                , low: 0.0
                , high: 130.0
                , colour: loadingColour
                , ticks: map (\(Scale.Stop stop) -> stop.at) (NonEmptyArray.toArray loadingStops)
                , format: numberText 0
                }
            )
        ]
  , lines: case mode of
      AnalysisLegend ->
        part "Line weight: taking it out (N-1)" 300.0
          [ swatches
              [ stroke "safe" mutedInk (severityWidth Grid.Safe) Solid
              , stroke "warning" mutedInk (severityWidth Grid.Warning) Solid
              , stroke "critical" mutedInk (severityWidth Grid.Critical) Solid
              ]
          ]
      ProtectionLegend ->
        part "Line state" 300.0
          [ swatches
              [ stroke "closed" (loadingColour 40.0) unratedWidth Solid
              , stroke "open" openColour 2.0 (CustomDash "7 5")
              , stroke "no source" deadColour 2.0 (CustomDash "1.5 4")
              ]
          ]
  , voltage:
      part "Bus fill: voltage, pu" (voltageWidth + 2.0 * inset)
        ( [ placed
              ( rampOf voltageWidth
                  { gradientId: "ge-voltage-ramp"
                  , low: voltageDomain.low
                  , high: voltageDomain.high
                  , colour: voltageColour
                  , ticks: [ defaultLimits.criticalVoltagePu, defaultLimits.warningVoltagePu, 1.0, voltageDomain.high ]
                  , format: numberText 2
                  }
              )
          ]
            -- Where the shedding relay acts, when the page knows: a longer
            -- tick, labelled on a second row so that it does not crowd the
            -- limits' labels.
            <> case shedAt of
              Nothing -> []
              Just shed ->
                [ elem Line [ num "x1" (voltageAt shed), num "y1" (belowTitle + 14.0), num "x2" (voltageAt shed), num "y2" 56.0, str "stroke" ink, num "stroke-width" 1.0 ] []
                , text [ num "x" (voltageAt shed), num "y" 67.0, str "text-anchor" "middle", str "class" "ge-legend-text" ] ("shed " <> numberText 2 shed)
                ]
        )
  , limits:
      part "Bus state: under a voltage limit" 230.0
        [ elem Rect [ num "x" 0.0, num "y" 27.0, num "width" 24.0, num "height" 7.0, str "fill" (voltageColour 0.93), str "class" "ge-busbar" ] []
        , elem Rect [ num "x" 0.0, num "y" 27.0, num "width" 24.0, num "height" 7.0, str "class" "ge-limit-outline" ] []
        , text [ num "x" 32.0, num "y" 35.0, str "class" "ge-legend-text" ] ("under " <> numberText 2 defaultLimits.warningVoltagePu <> " pu (N-1 warning)")
        , elem Rect [ num "x" 0.0, num "y" 53.0, num "width" 24.0, num "height" 7.0, str "fill" (voltageColour 0.89), str "class" "ge-busbar" ] []
        , elem Rect [ num "x" 0.0, num "y" 53.0, num "width" 24.0, num "height" 7.0, str "class" "ge-limit-outline" ] []
        , elem Rect [ num "x" (-3.5), num "y" 49.0, num "width" 31.0, num "height" 15.0, str "class" "ge-limit-ring" ] []
        , text [ num "x" 32.0, num "y" 61.0, str "class" "ge-legend-text" ] ("under " <> numberText 2 defaultLimits.criticalVoltagePu <> " pu (N-1 critical)")
        ]
  , symbols:
      part "Symbols" 180.0
        [ elem Rect [ num "x" 0.0, num "y" 27.0, num "width" 24.0, num "height" 7.0, str "fill" "#ffffff", str "class" "ge-busbar" ] []
        , text [ num "x" 30.0, num "y" 35.0, str "class" "ge-legend-text" ] "bus"
        , elem Circle [ num "cx" 82.0, num "cy" 30.5, num "r" 7.0, str "class" "ge-generator" ] []
        , text [ num "x" 94.0, num "y" 35.0, str "class" "ge-legend-text" ] "generator"
        , elem Rect [ num "x" 5.0, num "y" 50.0, num "width" 13.0, num "height" 13.0, str "class" "ge-ext-grid" ] []
        , text [ num "x" 30.0, num "y" 61.0, str "class" "ge-legend-text" ] "grid"
        , elem Path [ str "d" "M 77 52 L 87 52 L 82 61 Z", str "class" "ge-load ge-load-head" ] []
        , text [ num "x" 94.0, num "y" 61.0, str "class" "ge-legend-text" ] "load"
        ]
  }
  where
  height = 72.0

  loadingWidth = 260.0
  voltageWidth = 300.0
  voltageAt v = inset + voltageWidth * (v - voltageDomain.low) / (voltageDomain.high - voltageDomain.low)

  -- One drawing, `width` CSS pixels wide, with its title.
  part title width children =
    elem SVG
      [ str "viewBox" ("0 0 " <> show width <> " " <> show height)
      , num "width" width
      , num "height" height
      , str "class" "ge-legend"
      , str "role" "img"
      , str "aria-label" title
      ]
      ([ text [ num "x" 0.0, num "y" 14.0, str "class" "ge-legend-title" ] title ] <> children)

  -- A library drawing, under the title.
  placed tree = elem Group [ str "transform" ("translate(0," <> show belowTitle <> ")") ] [ tree ]

  stroke label colour width style = { label, color: colour, shape: SwatchStroke { style, width } }

  swatches items =
    placed
      ( Legend.legend
          { config: Legend.config
              { layout = { width: 300.0, height: 26.0, margin: { top: 13.0, right: 4.0, bottom: 4.0, left: 2.0 } }
              , swatchSize = 26.0
              , swatchLabelGap = 6.0
              , itemSpacing = 16.0
              }
          , items
          , theme: legendTheme
          }
      )
