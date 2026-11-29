-- | The single-line diagram and its legend, as HATS trees.
-- |
-- | Pure: a `Scene` in, a `Tree` out. Every encoding was decided in
-- | `GE.Diagram.Scene`; this module only places marks. There are no event
-- | handlers here either: each mark carries its id in a `data-` attribute,
-- | and the page's one listener on the diagram's box reads it
-- | (`GE.Component.App`), so the selection lives in Halogen and nowhere else.
-- |
-- | HATS reuses an element by its position among its siblings, and re-sets
-- | the attributes it is given without removing others. So every element
-- | here is given the same attributes on every render, and everything whose
-- | number varies is drawn by a keyed `forEach` inside a group of its own.
module GE.Diagram.Draw
  ( diagramTree
  , LegendMode(..)
  , legendTree
  ) where

import Prelude

import Data.Array (filter, range)
import Data.Int (toNumber)
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Number (sqrt)
import Data.Number.Format (fixed, toStringWith)
import Data.String as String
import GE.Diagram.Encoding (deadColour, ink, loadingColour, loadingStops, mutedInk, severityWidth, unratedWidth, voltageColour, voltageDomain)
import GE.Diagram.Layout (Point, Side(..), diagramHeight, diagramWidth, zoneLabel, zoneRegions)
import GE.Diagram.Scene (BranchMark, BusMark, Emphasis(..), LinePattern(..), LoadMark(..), Scene, Source(..), emphasisLabel, linePatternLabel)
import Grid.Types (BranchKind(..), Severity(..)) as Grid
import Hylograph.HATS (Attr, Tree, elem, forEach, staticNum, staticStr)
import Hylograph.Internal.Element.Types (ElementType(..))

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
        [ forEach "halos" Line (filter (\b -> b.emphasis == Focused || b.emphasis == Affected) scene.branches)
            (\b -> show (unwrap b.id))
            halo
        ]
    , elem Group [ str "class" "ge-branches" ]
        [ forEach "branches" Group scene.branches (\b -> show (unwrap b.id)) branchMark ]
    , elem Group [ str "class" "ge-buses" ]
        [ forEach "buses" Group scene.buses (\b -> show (unwrap b.id)) busMark ]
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
          [ str "class" "ge-line"
          , str "stroke" b.colour
          , num "stroke-width" (case b.pattern of
              Closed -> b.width
              _ -> 2.0)
          , str "stroke-dasharray" (case b.pattern of
              Closed -> "none"
              Open -> "7 5"
              Dead -> "1.5 4")
          , str "stroke-linecap" (if b.pattern == Dead then "round" else "butt")
          ]
      , text
          [ num "x" (middle.x + normal.x * 11.0)
          , num "y" (middle.y + normal.y * 11.0 + 3.5)
          , str "class" "ge-line-id"
          , str "text-anchor" "middle"
          ]
          (show (unwrap b.id))
      ]
        <> transformer
        <> openBreaker
        <> tag
    )
  where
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

  -- case30 as pandapower loads it has no transformers, but a branch kind is
  -- drawn as what it is: two rings on the line.
  transformer = case b.kind of
    Grid.Line -> []
    Grid.Transformer ->
      let
        c = middle
      in
        [ elem Circle [ num "cx" (c.x - 4.0 * dx / len), num "cy" (c.y - 4.0 * dy / len), num "r" 6.0, str "class" "ge-transformer" ] []
        , elem Circle [ num "cx" (c.x + 4.0 * dx / len), num "cy" (c.y + 4.0 * dy / len), num "r" 6.0, str "class" "ge-transformer" ] []
        ]

  openBreaker = case b.pattern of
    Open ->
      let
        p = at 0.22
      in
        [ elem Rect [ num "x" (p.x - 5.5), num "y" (p.y - 5.5), num "width" 11.0, num "height" 11.0, str "class" "ge-breaker-open" ] [] ]
    _ -> []

  tag = case b.tag of
    Nothing -> []
    Just words ->
      let
        p = { x: middle.x - normal.x * 16.0, y: middle.y - normal.y * 16.0 }
      in
        tagBox p words

-- | About how wide a run of bold text is, at a font size. LOCAL STAND-IN
-- | (columns/web/NEEDS.md): hylograph-components has `estimateTextWidth` in
-- | `Hylograph.Components.Legend` but does not export it.
boldTextWidth :: Number -> String -> Number
boldTextWidth fontSize words = fontSize * 0.6 * toNumber (String.length words)

-- | A device's words on a white box, so a line under it does not cut them.
tagBox :: Point -> String -> Array Tree
tagBox p words =
  let
    width = boldTextWidth 11.0 words + 12.0
  in
    [ elem Rect [ num "x" (p.x - width / 2.0), num "y" (p.y - 9.0), num "width" width, num "height" 17.0, num "rx" 2.0, str "class" "ge-tag-box" ] []
    , text [ num "x" p.x, num "y" (p.y + 3.5), str "text-anchor" "middle", str "class" "ge-tag" ] words
    ]

-- | One bus: its bar, coloured by voltage (hollow when de-energised), its id,
-- | its source and its load, and a device's tag.
busMark :: BusMark -> Tree
busMark b =
  elem Group
    [ str "class" ("ge-bus ge-bus--" <> emphasisLabel b.emphasis)
    , str "data-bus" (show (unwrap b.id))
    , str "data-voltage" (maybe "none" (numberText 4) b.voltagePu)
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
          , label
          ]
        <> tag
    )
  where
  at = b.placement.at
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
            , elem Rect [ num "x" (p.x - 8.0), num "y" (p.y - 8.0), num "width" 16.0, num "height" 16.0, str "class" "ge-grid" ] []
            , elem Path
                [ str "d" ("M " <> show (p.x - 8.0) <> " " <> show (p.y - 8.0) <> " l 16 16 M " <> show (p.x + 8.0) <> " " <> show (p.y - 8.0) <> " l -16 16")
                , str "class" "ge-grid-cross"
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

  tag = case b.tag of
    Nothing -> []
    Just words -> tagBox { x: at.x, y: at.y - 46.0 } words

-- =============================================================================
-- The legend: drawn beside the diagram, never on it
-- =============================================================================

data LegendMode = AnalysisLegend | ProtectionLegend

derive instance eqLegendMode :: Eq LegendMode

legendTree :: LegendMode -> Tree
legendTree mode =
  elem SVG
    [ str "viewBox" ("0 0 " <> show diagramWidth <> " 92")
    , str "preserveAspectRatio" "xMinYMin meet"
    , str "class" "ge-legend"
    , str "role" "img"
    , str "aria-label" "Legend"
    ]
    [ elem Defs []
        [ elem LinearGradient [ str "id" "ge-loading-ramp", str "x1" "0", str "x2" "1", str "y1" "0", str "y2" "0" ]
            (map (\s -> elem Stop [ str "offset" (numberText 3 (s.at / 130.0)), str "stop-color" s.colour ] []) loadingStops)
        , elem LinearGradient [ str "id" "ge-voltage-ramp", str "x1" "0", str "x2" "1", str "y1" "0", str "y2" "0" ]
            (map (\i -> let t = toNumber i / 10.0 in elem Stop [ str "offset" (numberText 2 t), str "stop-color" (voltageColour (voltageDomain.low + t * (voltageDomain.high - voltageDomain.low))) ] []) (range 0 10))
        ]
    , group 0.0 "Line colour: loading, % of rating"
        ( [ elem Rect [ num "x" 0.0, num "y" 26.0, num "width" 260.0, num "height" 10.0, str "fill" "url(#ge-loading-ramp)" ] [] ]
            <> map (\v -> tick (260.0 * v / 130.0) 36.0 (numberText 0 v)) [ 0.0, 60.0, 80.0, 100.0, 130.0 ]
        )
    , case mode of
        AnalysisLegend ->
          group 300.0 "Line weight: taking it out (N-1)"
            [ weight 0.0 Grid.Safe "safe"
            , weight 78.0 Grid.Warning "warning"
            , weight 172.0 Grid.Critical "critical"
            ]
        ProtectionLegend ->
          group 300.0 "Line state"
            [ swatchLine 0.0 "none" (loadingColour 40.0) unratedWidth "closed"
            , swatchLine 72.0 "7 5" (loadingColour 40.0) 2.0 "open"
            , swatchLine 140.0 "1.5 4" deadColour 2.0 "no source"
            ]
    , group 590.0 "Bus fill: voltage, pu"
        ( [ elem Rect [ num "x" 0.0, num "y" 26.0, num "width" 200.0, num "height" 10.0, str "fill" "url(#ge-voltage-ramp)", str "stroke" ink, num "stroke-width" 0.6 ] [] ]
            <> map (\v -> tick (200.0 * (v - voltageDomain.low) / (voltageDomain.high - voltageDomain.low)) 36.0 (numberText 2 v)) [ 0.95, 1.0, 1.05 ]
        )
    , group 830.0 "Symbols"
        [ elem Rect [ num "x" 0.0, num "y" 27.0, num "width" 24.0, num "height" 7.0, str "fill" "#ffffff", str "class" "ge-busbar" ] []
        , text [ num "x" 30.0, num "y" 35.0, str "class" "ge-legend-text" ] "bus"
        , elem Circle [ num "cx" 72.0, num "cy" 30.5, num "r" 7.0, str "class" "ge-generator" ] []
        , text [ num "x" 84.0, num "y" 35.0, str "class" "ge-legend-text" ] "generator"
        , elem Rect [ num "x" 0.0, num "y" 50.0, num "width" 13.0, num "height" 13.0, str "class" "ge-grid" ] []
        , text [ num "x" 30.0, num "y" 61.0, str "class" "ge-legend-text" ] "grid"
        , elem Path [ str "d" "M 67 52 L 77 52 L 72 61 Z", str "class" "ge-load ge-load-head" ] []
        , text [ num "x" 84.0, num "y" 61.0, str "class" "ge-legend-text" ] "load"
        ]
    ]
  where
  group x title children =
    elem Group [ str "transform" ("translate(" <> show (x + 8.0) <> ",0)") ]
      ([ text [ num "x" 0.0, num "y" 14.0, str "class" "ge-legend-title" ] title ] <> children)

  tick x y label =
    elem Group []
      [ elem Line [ num "x1" x, num "y1" y, num "x2" x, num "y2" (y + 5.0), str "stroke" mutedInk, num "stroke-width" 1.0 ] []
      , text [ num "x" x, num "y" (y + 17.0), str "text-anchor" "middle", str "class" "ge-legend-text" ] label
      ]

  weight x severity label = swatchLine x "none" mutedInk (severityWidth severity) label

  swatchLine x dash colour width label =
    elem Group []
      [ elem Line [ num "x1" x, num "y1" 31.0, num "x2" (x + 26.0), num "y2" 31.0, str "stroke" colour, num "stroke-width" width, str "stroke-dasharray" dash ] []
      , text [ num "x" (x + 32.0), num "y" 35.0, str "class" "ge-legend-text" ] label
      ]
