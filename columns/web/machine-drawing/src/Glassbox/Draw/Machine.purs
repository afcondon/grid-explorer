-- | A Glassbox machine as a HATS tree, laid out to be read.
-- |
-- | Everything drawn is derived from the artifact; nothing is per machine:
-- |
-- | - **The edges** are Glassbox's (`Glassbox.Edges.edgesOf`), resolved under
-- |   the machine's configured world. Each fact is tried at the values
-- |   Glassbox's own conformance table tries (`Glassbox.Conformance.worldsFor`):
-- |   a truth at false and true, a quantity at every whole number that can
-- |   change a comparison. `edgesOf`'s own enumeration tries every fact at
-- |   false and true only, which loses every edge guarded on a number
-- |   (`upstream/glassbox-machine-drawing.md`).
-- | - **The states** are placed as the shortest-path tree from the initial
-- |   state (`Glassbox.Draw.inducedFrom`), by Hylograph's tidy tree layout
-- |   (`Data.Graph.Layout.treeLayout`), with depth reading left to right or
-- |   top to bottom (`Direction`). Every size is in pixels and comes from the
-- |   type: a pill is as wide as the widest state name set in it, and the gaps
-- |   between layers and between siblings are options. So a drawing is meant
-- |   to be shown at its own size, where every label is the size it was set
-- |   at, rather than scaled to a box (`fittedLayout` chooses a direction for
-- |   a width).
-- | - **The edges' routes** are quadratic curves between the states' centres,
-- |   clipped at the pills. An edge bows only as far as it must: straight when
-- |   nothing is in its way, bowed apart from its reverse, and bowed further
-- |   until it clears every other state.
-- | - **The labels** are placed after every edge is routed: for each edge,
-- |   positions beside its curve at several points along it, on either side,
-- |   are tried, and the first that touches no state, no edge and no label
-- |   already placed is kept. A running deadline's words (its due time) have
-- |   room reserved under its label from the start, so nothing moves when it
-- |   starts or stops running.
-- | - **The drawing** is `machineTree`: a pill per state (two for a final
-- |   one), a curve per edge with its arrowhead and its event, an arrow into
-- |   the initial state. What the run says is laid on top as a `Highlight`:
-- |   the current state lit, the transition just taken marked, and the
-- |   deadline the current state is waiting on labelled with its due time.
-- |
-- | Hylograph's state-machine layout (`DataViz.Layout.StateMachine`) is the
-- | ancestor of this: its tree strategy fixes the direction and the spacing,
-- | its arcs bow at most 30 units whatever is in the way, and it places a
-- | label at a fixed offset from its arc's control point, so labels meet
-- | edges and each other near a busy state (`upstream/HYLOGRAPH-GAPS.md`, E).
-- |
-- | It depends on Glassbox and Hylograph only, so it can move to
-- | `glassbox-draw` as it is.
module Glassbox.Draw.Machine
  ( Style
  , defaultStyle
  , Direction(..)
  , LayoutOptions
  , defaultLayoutOptions
  , Highlight
  , Taken
  , noHighlight
  , Point
  , Box
  , Route(..)
  , CubicPoints
  , PlacedState
  , PlacedLabel
  , PlacedEdge
  , Laid
  , Weight(..)
  , textWidth
  , configured
  , edgesUnder
  , machineLayout
  , fittedLayout
  , machineTree
  , KeyItem(..)
  , keyItems
  , keyWords
  , machineKey
  ) where

import Prelude

import Data.Array (concatMap, find, foldl, (!!))
import Data.Array as Array
import Data.Char (toCharCode)
import Data.Graph.InducedTree (Induced)
import Data.Graph.Layout as GraphLayout
import Data.Int (ceil, floor, toNumber)
import Data.List (List(..))
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, isJust, maybe)
import Data.Number (abs, atan2, sqrt)
import Data.String (Pattern(..), joinWith, split)
import Data.String.CodeUnits (toCharArray)
import Data.Tuple (Tuple(..), snd)
import DataViz.Layout.StateMachine (State, Transition, arrowheadPathD)
import Glassbox.Conformance (worldsFor)
import Glassbox.Draw (EdgeExtra, StateExtra, describe, inducedFrom)
import Glassbox.Edges (Edge, EdgeKind(..), edgesOf, merge)
import Glassbox.Spec (ConfigId, EventId(..), EventSource(..), Spec, StateId(..), Value)
import Hylograph.HATS (Tree, elem, staticNum, staticStr)
import Hylograph.Internal.Element.Types (ElementType(..))

-- =============================================================================
-- Options
-- =============================================================================

-- | Colours and type family. The defaults are a light, restrained palette:
-- | ink for what is lit, grey for the rest. Sizes are the layout's
-- | (`LayoutOptions`), because they decide how much room everything takes.
type Style =
  { ink :: String
  , muted :: String
  , faint :: String
  , paper :: String
  , fontFamily :: String
  }

defaultStyle :: Style
defaultStyle =
  { ink: "#1d1f23"
  , muted: "#5f656f"
  , faint: "#9aa0a9"
  , paper: "#ffffff"
  , fontFamily: "\"Helvetica Neue\", Helvetica, Arial, system-ui, sans-serif"
  }

-- | Which way depth from the initial state reads.
data Direction = LeftToRight | TopToBottom

derive instance eqDirection :: Eq Direction

-- | How a machine is laid out. Every length is in pixels at the size the
-- | drawing is meant to be shown.
-- |
-- | - `stateText`: the words drawn in a state's pill, from its label (a long
-- |   label can be shortened; the full one is the state's title).
-- | - `layerGap`: clear space between one layer's pills and the next.
-- | - `siblingGap`: clear space between pills side by side in one layer.
-- | - `backEdgeBow`: how far an edge back over more than one layer bows
-- |   out, as a fraction of its length.
-- | - `pendingReserve`: the widest words a host will put under a running
-- |   deadline's label (`Highlight.pending`), so that room is kept for them.
type LayoutOptions =
  { direction :: Direction
  , stateText :: String -> String
  , stateFontSize :: Number
  , edgeFontSize :: Number
  , statePaddingX :: Number
  , stateHeight :: Number
  , layerGap :: Number
  , siblingGap :: Number
  , margin :: Number
  , backEdgeBow :: Number
  , pendingReserve :: String
  }

defaultLayoutOptions :: LayoutOptions
defaultLayoutOptions =
  { direction: LeftToRight
  , stateText: identity
  , stateFontSize: 15.0
  , edgeFontSize: 13.0
  , statePaddingX: 14.0
  , stateHeight: 32.0
  , layerGap: 70.0
  , siblingGap: 56.0
  , margin: 8.0
  , backEdgeBow: 0.25
  , pendingReserve: "due 00.000 s"
  }

-- =============================================================================
-- What a run says
-- =============================================================================

-- | A transition the machine has just taken. `deadline` says whether a
-- | deadline fired it, which picks the edge when an event and a deadline
-- | both lead from one state to another.
type Taken = { from :: StateId, to :: StateId, deadline :: Boolean }

-- | What a run says about the machine at one moment.
-- |
-- | - `current`: the state it is in, lit.
-- | - `taken`: the transition that brought it there, marked.
-- | - `pending`: words for the deadline the current state is waiting on
-- |   (when it falls due, say), set under that deadline's label.
type Highlight =
  { current :: Maybe StateId
  , taken :: Maybe Taken
  , pending :: Maybe String
  }

noHighlight :: Highlight
noHighlight = { current: Nothing, taken: Nothing, pending: Nothing }

-- =============================================================================
-- The machine as it runs
-- =============================================================================

-- | The machine with its config set: each setting replaces its config's
-- | default, so that everything derived from the spec (the edges, the
-- | values worth trying) is derived from the machine as it runs.
configured :: Array (Tuple ConfigId Value) -> Spec -> Spec
configured settings spec = spec { config = map set spec.config }
  where
  set decl = maybe decl (\value -> decl { default = value }) (snd <$> find (\(Tuple id _) -> id == decl.id) settings)

-- | The edges of a configured machine, every fact tried at the values
-- | Glassbox's conformance table tries for its kind.
edgesUnder :: Spec -> Array Edge
edgesUnder spec =
  merge (concatMap (\(Tuple _ world) -> edgesOf options world spec) worlds)
  where
  options = { showRefusals: true, factsUnknown: false }
  worlds = worldsFor spec { config: [], facts: map _.id spec.facts }

-- =============================================================================
-- Geometry
-- =============================================================================

type Point = { x :: Number, y :: Number }

-- | A box by its top-left corner.
type Box = { x :: Number, y :: Number, width :: Number, height :: Number }

-- | An edge's route: a quadratic curve between two states, or a cubic one
-- | (an edge back to an earlier layer, which leaves and arrives sideways; a
-- | loop out of one state and back).
data Route
  = Curve { start :: Point, control :: Point, end :: Point }
  | Cubic CubicPoints

type CubicPoints = { start :: Point, control1 :: Point, control2 :: Point, end :: Point }

pointAt :: Route -> Number -> Point
pointAt route t = case route of
  Curve c -> quadratic c.start c.control c.end t
  Cubic c ->
    let
      u = 1.0 - t
      a = u * u * u
      b = 3.0 * u * u * t
      d = 3.0 * u * t * t
      e = t * t * t
    in
      { x: a * c.start.x + b * c.control1.x + d * c.control2.x + e * c.end.x
      , y: a * c.start.y + b * c.control1.y + d * c.control2.y + e * c.end.y
      }

quadratic :: Point -> Point -> Point -> Number -> Point
quadratic p0 p1 p2 t =
  let
    u = 1.0 - t
  in
    { x: u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x
    , y: u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y
    }

cubicAt :: CubicPoints -> Number -> Point
cubicAt c t = pointAt (Cubic c) t

-- | The part of a cubic between `t0` and `t1`, as a cubic of its own (de
-- | Casteljau: split at `t1`, then split the first part again).
cubicBetween :: Number -> Number -> CubicPoints -> CubicPoints
cubicBetween t0 t1 c = (splitAt (if t1 > 0.0 then t0 / t1 else 0.0) (splitAt t1 c).before).after
  where
  lerp u a b = { x: a.x + u * (b.x - a.x), y: a.y + u * (b.y - a.y) }
  splitAt u q =
    let
      ab = lerp u q.start q.control1
      bc = lerp u q.control1 q.control2
      cd = lerp u q.control2 q.end
      abc = lerp u ab bc
      bcd = lerp u bc cd
      middle = lerp u abc bcd
    in
      { before: { start: q.start, control1: ab, control2: abc, end: middle }
      , after: { start: middle, control1: bcd, control2: cd, end: q.end }
      }

-- | The direction of travel at `t`, as a unit vector.
tangentAt :: Route -> Number -> Point
tangentAt route t = normalised case route of
  Curve c ->
    { x: 2.0 * (1.0 - t) * (c.control.x - c.start.x) + 2.0 * t * (c.end.x - c.control.x)
    , y: 2.0 * (1.0 - t) * (c.control.y - c.start.y) + 2.0 * t * (c.end.y - c.control.y)
    }
  Cubic c ->
    let
      u = 1.0 - t
    in
      { x: 3.0 * u * u * (c.control1.x - c.start.x) + 6.0 * u * t * (c.control2.x - c.control1.x) + 3.0 * t * t * (c.end.x - c.control2.x)
      , y: 3.0 * u * u * (c.control1.y - c.start.y) + 6.0 * u * t * (c.control2.y - c.control1.y) + 3.0 * t * t * (c.end.y - c.control2.y)
      }

normalised :: Point -> Point
normalised p =
  let
    length = sqrt (p.x * p.x + p.y * p.y)
  in
    if length > 0.0 then { x: p.x / length, y: p.y / length } else { x: 1.0, y: 0.0 }

routePathD :: Route -> String
routePathD = case _ of
  Curve c -> "M " <> pair c.start <> " Q " <> pair c.control <> " " <> pair c.end
  Cubic c -> "M " <> pair c.start <> " C " <> pair c.control1 <> " " <> pair c.control2 <> " " <> pair c.end
  where
  pair p = show p.x <> " " <> show p.y

samplesOf :: Int -> Route -> Array Point
samplesOf count route = map (\i -> pointAt route (toNumber i / toNumber count)) (Array.range 0 count)

-- | Whether a point is inside a pill (a box with fully rounded ends) grown
-- | by `grow` on every side.
insidePill :: Number -> Box -> Point -> Boolean
insidePill grow box p =
  let
    radius = box.height / 2.0 + grow
    centreX = box.x + box.width / 2.0
    centreY = box.y + box.height / 2.0
    straight = max 0.0 (box.width / 2.0 - box.height / 2.0)
    dx = max 0.0 (abs (p.x - centreX) - straight)
    dy = p.y - centreY
  in
    dx * dx + dy * dy <= radius * radius

insideBox :: Number -> Box -> Point -> Boolean
insideBox grow box p =
  p.x >= box.x - grow && p.x <= box.x + box.width + grow
    && p.y >= box.y - grow && p.y <= box.y + box.height + grow

overlaps :: Number -> Box -> Box -> Boolean
overlaps grow a b =
  a.x - grow < b.x + b.width && b.x - grow < a.x + a.width
    && a.y - grow < b.y + b.height && b.y - grow < a.y + a.height

-- =============================================================================
-- Text
-- =============================================================================

data Weight = Regular | Bold

derive instance eqWeight :: Eq Weight

-- | An estimate of a line's width, in pixels, from Helvetica's advance
-- | widths, with a little to spare for its relatives (Helvetica Neue, Arial).
-- | Exact enough to give each label room; a page check measures the real
-- | boxes.
textWidth :: Weight -> Number -> String -> Number
textWidth weight size text = 1.06 * size * foldl (\sum c -> sum + advance weight c) 0.0 (toCharArray text) / 1000.0

advance :: Weight -> Char -> Number
advance weight c
  | c >= 'a' && c <= 'z' = fromMaybe 556.0 (table !! (toCharCode c - toCharCode 'a'))
      where
      table = case weight of
        Regular -> [ 556.0, 556.0, 500.0, 556.0, 556.0, 278.0, 556.0, 556.0, 222.0, 222.0, 500.0, 222.0, 833.0, 556.0, 556.0, 556.0, 556.0, 333.0, 500.0, 278.0, 556.0, 500.0, 722.0, 500.0, 500.0, 500.0 ]
        Bold -> [ 556.0, 611.0, 556.0, 611.0, 556.0, 333.0, 611.0, 611.0, 278.0, 278.0, 556.0, 278.0, 889.0, 611.0, 611.0, 611.0, 611.0, 389.0, 556.0, 333.0, 611.0, 556.0, 778.0, 556.0, 556.0, 500.0 ]
  | c >= 'A' && c <= 'Z' = fromMaybe 667.0 (table !! (toCharCode c - toCharCode 'A'))
      where
      table = case weight of
        Regular -> [ 667.0, 667.0, 722.0, 722.0, 667.0, 611.0, 778.0, 722.0, 278.0, 500.0, 667.0, 556.0, 833.0, 722.0, 778.0, 667.0, 778.0, 722.0, 667.0, 611.0, 722.0, 667.0, 944.0, 667.0, 667.0, 611.0 ]
        Bold -> [ 722.0, 722.0, 722.0, 722.0, 667.0, 611.0, 778.0, 722.0, 278.0, 556.0, 722.0, 611.0, 833.0, 722.0, 778.0, 667.0, 778.0, 722.0, 667.0, 611.0, 722.0, 667.0, 944.0, 667.0, 667.0, 611.0 ]
  | c >= '0' && c <= '9' = 556.0
  | otherwise = case c of
      ' ' -> 278.0
      '-' -> 333.0
      '.' -> 278.0
      ',' -> 278.0
      ':' -> if weight == Bold then 333.0 else 278.0
      '(' -> 333.0
      ')' -> 333.0
      _ -> 556.0

-- =============================================================================
-- The layout
-- =============================================================================

type PlacedState =
  { state :: State StateExtra
  , layer :: Int
  , text :: String
  , centre :: Point
  , box :: Box
  }

-- | A label, for one or more edges (`edges`, indices into `Laid.edges`):
-- | its words and its box. The events' ids are its first line; on a
-- | deadline a second line is kept under them for the host's words.
type PlacedLabel =
  { box :: Box
  , text :: String
  , kind :: EdgeKind
  , edges :: Array Int
  }

type PlacedEdge =
  { transition :: Transition EdgeExtra
  , route :: Route
  , tip :: Point
  , angle :: Number
  , disturbance :: Boolean
  }

-- | A machine laid out: everything in pixels, `viewBox` its extent.
type Laid =
  { direction :: Direction
  , states :: Array PlacedState
  , edges :: Array PlacedEdge
  , labels :: Array PlacedLabel
  , initialArrow :: Maybe { from :: Point, to :: Point }
  , viewBox :: Box
  , stateFontSize :: Number
  , edgeFontSize :: Number
  , lineHeight :: Number
  }

-- | The layout, for whichever of `candidates` first fits `width`; if none
-- | does, the narrowest. A page passes, in its order of preference, the
-- | layouts it would accept (say, left to right, then top to bottom), and
-- | shows the result at its own size.
fittedLayout :: Number -> Array LayoutOptions -> Spec -> Maybe Laid
fittedLayout width candidates spec = go [] (Array.toUnfoldable candidates)
  where
  -- In order, laying out each only when the one before it did not fit.
  go tried = case _ of
    Nil -> Array.head (Array.sortWith _.viewBox.width tried)
    Cons options rest ->
      let
        laid = machineLayout options spec
      in
        if laid.viewBox.width <= width then Just laid else go (Array.snoc tried laid) rest

-- | The machine laid out as the tree a run experiences: depth from the
-- | initial state, along `options.direction`.
machineLayout :: LayoutOptions -> Spec -> Laid
machineLayout options spec =
  { direction: options.direction
  , states
  , edges: withKinds
  , labels
  , initialArrow
  , viewBox
  , stateFontSize: options.stateFontSize
  , edgeFontSize: options.edgeFontSize
  , lineHeight
  }
  where
  edges = edgesUnder spec
  -- `describe` labels an edge with its events' labels, which are sentences;
  -- the drawing labels it with their ids, which are terse and are what the
  -- rules name. `describe` keeps the edges' order.
  described0 = describe spec edges
  described = described0
    { transitions = Array.zipWith (\edge t -> t { label = joinWith ", " (map rawEvent edge.events) }) edges described0.transitions }
  rawEvent (EventId e) = e
  root = raw spec.initial
  induced = inducedFrom described root

  lineHeight = options.edgeFontSize * 1.25
  pillWidth = 2.0 * options.statePaddingX
    + foldl (\widest s -> max widest (textWidth Bold options.stateFontSize (options.stateText s.label))) 0.0 described.states
  pillHeight = options.stateHeight

  states = placeStates options induced pillWidth pillHeight described.states

  routed = routeEdges options states described.transitions
  disturbanceOf t = t.extra.kind == OnEvent && Array.all (fromUser spec) (eventsOf t)
  withKinds = map (\r -> r { disturbance = disturbanceOf r.transition }) routed

  -- From the left in either direction: the initial state is alone in its
  -- layer, so the left is free, and top to bottom it costs no height.
  initialArrow = do
    initial <- find _.state.isInitial states
    pure { from: { x: initial.box.x - 26.0, y: initial.centre.y }, to: { x: initial.box.x - 3.0, y: initial.centre.y } }

  labels = placeLabels options lineHeight states initialArrow withKinds

  viewBox = boundsOf options.margin states withKinds labels initialArrow

-- | The states placed by Hylograph's tidy tree layout, each a pill of the
-- | given size. A state the initial state cannot reach is parked in a layer
-- | of its own after the last: it is a finding, not something to drop.
placeStates :: LayoutOptions -> Induced String -> Number -> Number -> Array (State StateExtra) -> Array PlacedState
placeStates options induced pillWidth pillHeight described = map place described
  where
  -- Along a layer the pitch is a pill across plus the sibling gap; between
  -- layers, a pill along plus the layer gap.
  across = case options.direction of
    LeftToRight -> pillHeight
    TopToBottom -> pillWidth
  along = case options.direction of
    LeftToRight -> pillWidth
    TopToBottom -> pillHeight
  config =
    { nodeWidth: across + options.siblingGap
    , nodeHeight: along + options.layerGap
    , orientation: case options.direction of
        LeftToRight -> GraphLayout.Horizontal
        TopToBottom -> GraphLayout.Vertical
    , reversed: false
    }
  tree = GraphLayout.treeLayout config induced.root induced.children
  deepest = foldl (\d n -> max d n.layer) 0 tree
  -- (layer, position along the layer) of each placed state
  positions = Map.fromFoldable
    ( map (\n -> Tuple n.id (layerAndOffset n)) tree
        <> Array.mapWithIndex (\i id -> Tuple id { layer: deepest + 1, offset: toNumber i * config.nodeWidth + config.nodeWidth / 2.0 }) induced.unreachable
    )
  layerAndOffset n = case options.direction of
    LeftToRight -> { layer: n.layer, offset: n.y }
    TopToBottom -> { layer: n.layer, offset: n.x }
  -- The layout puts its first leaf's centre half a pitch in; start at zero.
  leastOffset = foldl (\least p -> min least p.offset) 1.0e9 (Array.fromFoldable (Map.values positions))
  place state =
    let
      p = fromMaybe { layer: 0, offset: 0.0 } (Map.lookup state.id positions)
      depth = toNumber p.layer * config.nodeHeight + along / 2.0
      side = p.offset - leastOffset + across / 2.0
      centre = case options.direction of
        LeftToRight -> { x: depth, y: side }
        TopToBottom -> { x: side, y: depth }
    in
      { state
      , layer: p.layer
      , text: options.stateText state.label
      , centre
      , box: { x: centre.x - pillWidth / 2.0, y: centre.y - pillHeight / 2.0, width: pillWidth, height: pillHeight }
      }

-- | Where an edge sits among those sharing its endpoints: same-direction
-- | siblings fan out side by side; an edge whose reverse exists bows apart
-- | from it.
type Siblings = { index :: Int, count :: Int, hasReverse :: Boolean }

siblingsOf :: Array (Transition EdgeExtra) -> Array Siblings
siblingsOf transitions = Array.mapWithIndex info transitions
  where
  info i t =
    let
      mates = Array.mapMaybe identity (Array.mapWithIndex (\j s -> if s.from == t.from && s.to == t.to then Just j else Nothing) transitions)
    in
      { index: fromMaybe 0 (Array.elemIndex i mates)
      , count: Array.length mates
      , hasReverse: t.from /= t.to && Array.any (\s -> s.from == t.to && s.to == t.from) transitions
      }

-- | Each edge routed. Gaps, in pixels: an arrow stops this far short of its
-- | pill; a curve keeps this far off every other state.
arrowGap :: Number
arrowGap = 3.0

stateClearance :: Number
stateClearance = 9.0

routeEdges :: LayoutOptions -> Array PlacedState -> Array (Transition EdgeExtra) -> Array PlacedEdge
routeEdges options states transitions = Array.zipWith route (siblingsOf transitions) transitions
  where
  stateOf id = find (\s -> s.state.id == id) states
  route siblings t = case stateOf t.from, stateOf t.to of
    Just from, Just to
      | t.from == t.to -> loopEdge states from t
      | otherwise -> curveEdge options states siblings from to t
    _, _ ->
      let
        origin = { x: 0.0, y: 0.0 }
      in
        { transition: t, route: Curve { start: origin, control: origin, end: origin }, tip: origin, angle: 0.0, disturbance: false }

-- | A curve between two states that bows as little as it can: its preferred
-- | bow, then further out, a step at a time, until it clears every other
-- | state. Preferred: none; apart from its reverse; fanned among its
-- | siblings; and for an edge back over more than one layer (a return to an
-- | earlier state), `backEdgeBow` of its length, either way, so that it
-- | swings wide of the states between and leaves room beside them for
-- | labels.
curveEdge :: LayoutOptions -> Array PlacedState -> Siblings -> PlacedState -> PlacedState -> Transition EdgeExtra -> PlacedEdge
curveEdge options states siblings from to t =
  { transition: t, route: chosen.route, tip: chosen.route # endOf, angle: angleAt chosen.route 1.0, disturbance: false }
  where
  dx = to.centre.x - from.centre.x
  dy = to.centre.y - from.centre.y
  distance = sqrt (dx * dx + dy * dy)
  normal = { x: dy / distance, y: -dx / distance }
  middle = { x: (from.centre.x + to.centre.x) / 2.0, y: (from.centre.y + to.centre.y) / 2.0 }
  pairedBow = 18.0
  fanStep = 20.0
  step = 16.0
  slot = toNumber siblings.index - toNumber (siblings.count - 1) / 2.0
  preferred = (if siblings.hasReverse then pairedBow else 0.0) + slot * fanStep
  back = from.layer - to.layer >= 2
  -- (A quadratic's apex stands half as far out as its control point,
  -- which is placed at twice the bow.)
  wide = options.backEdgeBow * distance
  -- An edge with a reverse keeps to its own side (the reverse bows to the
  -- other); any other tries both sides, nearest first.
  steps = Array.range 1 16
  bows
    | siblings.hasReverse = [ preferred ] <> map (\k -> preferred + toNumber k * step) steps
    | back = concatMap (\k -> [ wide + toNumber k * step, -wide - toNumber k * step ]) (Array.range 0 16)
    | otherwise = [ preferred ] <> concatMap (\k -> [ preferred + toNumber k * step, preferred - toNumber k * step ]) steps
  others = Array.filter (\s -> s.state.id /= from.state.id && s.state.id /= to.state.id) states
  -- Across the layers: sideways top to bottom, up and down left to right.
  lateral = case options.direction of
    TopToBottom -> { x: 1.0, y: 0.0 }
    LeftToRight -> { x: 0.0, y: 1.0 }
  sideways = back && options.backEdgeBow > 0.0
  attempt bow =
    let
      route
        | sideways =
            -- Both controls out to the side by the bow: the curve leaves its
            -- state and arrives at the other sideways, clear of the states
            -- between and of the labels beside them.
            clippedCubic from to
              { start: from.centre
              , control1: { x: from.centre.x + lateral.x * bow * 4.0 / 3.0, y: from.centre.y + lateral.y * bow * 4.0 / 3.0 }
              , control2: { x: to.centre.x + lateral.x * bow * 4.0 / 3.0, y: to.centre.y + lateral.y * bow * 4.0 / 3.0 }
              , end: to.centre
              }
        | otherwise =
            let
              control = { x: middle.x + normal.x * bow * 2.0, y: middle.y + normal.y * bow * 2.0 }
            in
              clipped from to { start: from.centre, control, end: to.centre }
      hits = Array.length (Array.filter (\p -> Array.any (\s -> insidePill stateClearance s.box p) others) (samplesOf 40 route))
    in
      { route, hits }
  attempts = map attempt bows
  chosen = case find (\a -> a.hits == 0) attempts of
    Just clear -> clear
    Nothing -> fromMaybe (attempt preferred) (Array.head (Array.sortWith _.hits attempts))

endOf :: Route -> Point
endOf = case _ of
  Curve c -> c.end
  Cubic c -> c.end

angleAt :: Route -> Number -> Number
angleAt route t =
  let
    d = tangentAt route t
  in
    atan2 d.y d.x

-- | The part of a centre-to-centre curve outside both pills (and `arrowGap`
-- | off them), as a curve of its own.
clipped :: PlacedState -> PlacedState -> { start :: Point, control :: Point, end :: Point } -> Route
clipped from to c = Curve
  { start: quadratic c.start c.control c.end t0
  , control:
      { x: (1.0 - t0) * (1.0 - t1) * c.start.x + ((1.0 - t0) * t1 + t0 * (1.0 - t1)) * c.control.x + t0 * t1 * c.end.x
      , y: (1.0 - t0) * (1.0 - t1) * c.start.y + ((1.0 - t0) * t1 + t0 * (1.0 - t1)) * c.control.y + t0 * t1 * c.end.y
      }
  , end: quadratic c.start c.control c.end t1
  }
  where
  at = quadratic c.start c.control c.end
  t0 = crossing (\t -> insidePill arrowGap from.box (at t)) 0.0 1.0
  t1 = crossing (\t -> not (insidePill arrowGap to.box (at t))) 0.0 1.0

-- | The same for a cubic.
clippedCubic :: PlacedState -> PlacedState -> CubicPoints -> Route
clippedCubic from to c = Cubic (cubicBetween t0 t1 c)
  where
  t0 = crossing (\t -> insidePill arrowGap from.box (cubicAt c t)) 0.0 1.0
  t1 = crossing (\t -> not (insidePill arrowGap to.box (cubicAt c t))) 0.0 1.0

-- | Where a predicate that holds at `low` stops holding, by bisection.
crossing :: (Number -> Boolean) -> Number -> Number -> Number
crossing holds = go 24
  where
  go n low high
    | n <= 0 = (low + high) / 2.0
    | otherwise =
        let
          mid = (low + high) / 2.0
        in
          if holds mid then go (n - 1) mid high else go (n - 1) low mid

-- | A loop out of a state and back, on the side away from the others.
loopEdge :: Array PlacedState -> PlacedState -> Transition EdgeExtra -> PlacedEdge
loopEdge states state t =
  { transition: t, route, tip: end, angle: angleAt route 1.0, disturbance: false }
  where
  count = toNumber (Array.length states)
  centroid =
    { x: foldl (\sum s -> sum + s.centre.x) 0.0 states / count
    , y: foldl (\sum s -> sum + s.centre.y) 0.0 states / count
    }
  -- Above or below the pill, whichever is away from the rest.
  up = if state.centre.y <= centroid.y then -1.0 else 1.0
  edgeY = state.centre.y + up * (state.box.height / 2.0 + arrowGap)
  start = { x: state.centre.x - 10.0, y: edgeY }
  end = { x: state.centre.x + 10.0, y: edgeY }
  route = Cubic
    { start
    , control1: { x: state.centre.x - 26.0, y: edgeY + up * 34.0 }
    , control2: { x: state.centre.x + 26.0, y: edgeY + up * 34.0 }
    , end
    }

-- | The labels, one for each group of edges that say the same thing, each
-- | placed beside its edges.
-- |
-- | **Groups.** An edge and its reverse that carry the same events, of the
-- | same kind, share one label (`current-changed` both ways between two
-- | states). So do edges out of one state that carry the same events, of the
-- | same kind (one deadline whose guard sends it to one state or another):
-- | one label, near where they part. Edges of the disturbance are not
-- | labelled: they lead from every state to one, and their style says what
-- | they are.
-- |
-- | **Places.** For each edge of a group, boxes beside its curve at points
-- | along it, on either side, at a few distances, centred on the point or
-- | hanging back or forward from it. Each is charged for every state, label
-- | and stretch of edge it touches (heavily), then for its distance from the
-- | farthest edge of its group (lightly), and the cheapest is kept. The
-- | groups with the shortest edges, which have the fewest places to offer,
-- | choose first.
placeLabels :: LayoutOptions -> Number -> Array PlacedState -> Maybe { from :: Point, to :: Point } -> Array PlacedEdge -> Array PlacedLabel
placeLabels options lineHeight states initialArrow edges =
  foldl (\taken group -> Array.snoc taken (placeGroup taken group)) [] ordered
  where
  indexed = Array.mapWithIndex Tuple edges
  labelled = Array.filter (\(Tuple _ e) -> not e.disturbance) indexed

  -- A group's key: the pair of states (either way round) when the reverse
  -- says the same; else the source.
  sameAs a b = a.transition.label == b.transition.label && a.transition.extra.kind == b.transition.extra.kind
  keyOf (Tuple _ e) =
    let
      t = e.transition
      reverse = Array.any (\(Tuple _ o) -> o.transition.from == t.to && o.transition.to == t.from && sameAs o e) labelled
    in
      if reverse then "pair " <> min t.from t.to <> " " <> max t.from t.to <> " " <> t.label
      else "from " <> t.from <> " " <> t.label
  groups = map (map fst') (Array.groupAllBy (comparing keyOf) labelled # map Array.fromFoldable)
  fst' (Tuple index _) = index
  memberEdges group = Array.mapMaybe (\index -> edges !! index) group
  ordered = Array.sortWith (\group -> foldl (\shortest e -> min shortest (lengthOf e.route)) 1.0e9 (memberEdges group)) groups

  -- Every edge sampled every 2 px or so, so no line can pass between two
  -- samples and through a box's corner unseen.
  sampled e = samplesOf (max 8 (ceil (lengthOf e.route / 2.0))) e.route
  lines = map withExtent
    ( map sampled edges
        <> maybe [] (\a -> [ map (\i -> let f = toNumber i / 12.0 in { x: a.from.x + f * (a.to.x - a.from.x), y: a.from.y + f * (a.to.y - a.from.y) }) (Array.range 0 12) ]) initialArrow
    )
  -- Each line with its extent, so a box far from it is passed over at once.
  withExtent points =
    let
      e = foldl (\acc p -> { minX: min acc.minX p.x, minY: min acc.minY p.y, maxX: max acc.maxX p.x, maxY: max acc.maxY p.y }) { minX: 1.0e9, minY: 1.0e9, maxX: -1.0e9, maxY: -1.0e9 } points
    in
      { points, extent: { x: e.minX, y: e.minY, width: e.maxX - e.minX, height: e.maxY - e.minY } }
  drawn = boundsOf 0.0 states edges [] initialArrow

  placeGroup taken group =
    let
      members = memberEdges group
      first = fromMaybe dummy (Array.head members)
      kind = first.transition.extra.kind
      text = first.transition.label
      lines = if kind == OnDeadline then 2 else 1
      width = max (textWidth Bold options.edgeFontSize text) (if lines == 2 then textWidth Bold options.edgeFontSize options.pendingReserve else 0.0)
      height = toNumber lines * lineHeight
      memberSamples = map (\e -> samplesOf 24 e.route) members
      candidates = do
        member <- members
        slide <- [ 0.0, -0.6, 0.6, -1.0, 1.0 ]
        gap <- [ 4.0, 10.0, 18.0, 30.0 ]
        t <- alongs
        side <- [ 1.0, -1.0 ]
        pure (candidate member.route width height t gap side slide)
      -- How far a box reaches past the states and the edges: a label is
      -- kept within the drawing where it can be, so it does not widen it.
      outside box =
        max 0.0 (drawn.x - box.x) + max 0.0 (box.x + box.width - (drawn.x + drawn.width))
          + max 0.0 (drawn.y - box.y) + max 0.0 (box.y + box.height - (drawn.y + drawn.height))
      -- How far the box is from the farthest of its edges.
      reachOf box = foldl (\farthest points -> max farthest (foldl (\nearest p -> min nearest (distanceToBox box p)) 1.0e9 points)) 0.0 memberSamples
      cost box = toNumber (conflicts taken box) + reachOf box + 2.0 * outside box
      fallback = { x: 0.0, y: 0.0, width, height }
      -- The cheapest candidate, the first of equals (as a stable sort's
      -- head would be), costing each once: `sortWith` would cost one at
      -- every comparison, about twenty times over for 600 candidates.
      best = maybe fallback _.box (foldl cheaper Nothing candidates)
      cheaper kept box =
        let
          c = cost box
        in
          case kept of
            Just k | k.cost <= c -> kept
            _ -> Just { box, cost: c }
    in
      { box: best, text, kind, edges: group }

  dummy =
    let
      origin = { x: 0.0, y: 0.0 }
    in
      { transition: { from: "", to: "", label: "", extra: { kind: OnEvent, reason: Nothing, role: Nothing } }
      , route: Curve { start: origin, control: origin, end: origin }
      , tip: origin
      , angle: 0.0
      , disturbance: false
      }

  -- Nearest the middle first.
  alongs = [ 0.5, 0.45, 0.55, 0.4, 0.6, 0.35, 0.65, 0.3, 0.7, 0.25, 0.75, 0.2, 0.8, 0.15, 0.85 ]

  -- Touching a state, a label or an edge is never wanted, and each one
  -- touched costs the same (an edge, a little more for how much of it); the
  -- distance from the edges and from the drawing only chooses among the
  -- places that touch nothing.
  conflicts taken box =
    10000 * Array.length (Array.filter (\st -> overlaps 4.0 box st.box) states)
      + 10000 * Array.length (Array.filter (\l -> overlaps 4.0 box l.box) taken)
      + foldl (\sum line -> if overlaps 4.0 box line.extent then sum + touchingCost (Array.length (Array.filter (insideBox 3.0 box) line.points)) else sum) 0 lines
  touchingCost touching = if touching > 0 then 10000 + 100 * touching else 0

distanceToBox :: Box -> Point -> Number
distanceToBox box p =
  let
    dx = max 0.0 (max (box.x - p.x) (p.x - (box.x + box.width)))
    dy = max 0.0 (max (box.y - p.y) (p.y - (box.y + box.height)))
  in
    sqrt (dx * dx + dy * dy)

-- | A label's box beside a route at `t`, `gap` off it on `side` (1: the
-- | left of travel, -1: the right), slid along the route by `slide` of its
-- | own length that way (0: centred on the point; -0.6 or 0.6: hanging back
-- | or forward from it).
candidate :: Route -> Number -> Number -> Number -> Number -> Number -> Number -> Box
candidate route width height t gap side slide =
  { x: centre.x - width / 2.0, y: centre.y - height / 2.0, width, height }
  where
  p = pointAt route t
  d = tangentAt route t
  normal = { x: side * d.y, y: -side * d.x }
  reach = abs normal.x * width / 2.0 + abs normal.y * height / 2.0 + gap
  offsetY = normal.y * reach
  along = slide * (abs d.x * width / 2.0 + abs d.y * height / 2.0)
  centre = { x: p.x + normal.x * reach + d.x * along, y: p.y + offsetY + d.y * along }

lengthOf :: Route -> Number
lengthOf route = snd (foldl step (Tuple (pointAt route 0.0) 0.0) (Array.drop 1 (samplesOf 24 route)))
  where
  step (Tuple last total) p =
    let
      dx = p.x - last.x
      dy = p.y - last.y
    in
      Tuple p (total + sqrt (dx * dx + dy * dy))

boundsOf :: Number -> Array PlacedState -> Array PlacedEdge -> Array PlacedLabel -> Maybe { from :: Point, to :: Point } -> Box
boundsOf margin states edges labels initialArrow =
  { x: extent.minX - margin
  , y: extent.minY - margin
  , width: extent.maxX - extent.minX + 2.0 * margin
  , height: extent.maxY - extent.minY + 2.0 * margin
  }
  where
  -- A final state's second ring stands 4 px outside its pill.
  stateCorners = concatMap (\s -> corners (grown 5.0 s.box)) states
  labelCorners = concatMap (corners <<< _.box) labels
  curvePoints = concatMap (\e -> samplesOf 24 e.route) edges
  arrowPoints = maybe [] (\a -> [ a.from, a.to ]) initialArrow
  points = stateCorners <> labelCorners <> curvePoints <> arrowPoints
  extent = foldl widen { minX: 1.0e9, minY: 1.0e9, maxX: -1.0e9, maxY: -1.0e9 } points
  widen acc p = { minX: min acc.minX p.x, minY: min acc.minY p.y, maxX: max acc.maxX p.x, maxY: max acc.maxY p.y }
  corners b = [ { x: b.x, y: b.y }, { x: b.x + b.width, y: b.y + b.height } ]
  grown g b = { x: b.x - g, y: b.y - g, width: b.width + 2.0 * g, height: b.height + 2.0 * g }

-- =============================================================================
-- The drawing
-- =============================================================================

-- | The drawing, at its own size: the `<svg>`'s width and height are the
-- | layout's, in pixels, so every label is the size it was set at. A page
-- | that has less room should let the box scroll rather than shrink it.
-- |
-- | Each state is a group with `data-state` (its id) and, when lit,
-- | `data-current`; each edge a group with `data-from`, `data-to`,
-- | `data-kind` and, when marked, `data-taken` or `data-pending`; each label
-- | a group of class `gbm-label`. So a page or a check can read what is drawn
-- | without reading geometry.
machineTree :: Style -> Spec -> Highlight -> Laid -> Tree
machineTree style spec highlight laid =
  elem SVG
    [ staticStr "viewBox" (show box.x <> " " <> show box.y <> " " <> show box.width <> " " <> show box.height)
    , staticNum "width" box.width
    , staticNum "height" box.height
    , staticStr "class" "gbm-machine"
    , staticStr "role" "img"
    , staticStr "aria-label" spec.title
    , staticStr "data-machine" spec.id
    , staticStr "data-direction" (case laid.direction of
        LeftToRight -> "left-to-right"
        TopToBottom -> "top-to-bottom")
    ]
    ( initial
        -- Quiet edges first, then the marked ones, so a marked edge is never
        -- drawn under another; states over every edge; labels last, over
        -- everything, though they are placed clear of it.
        <> map (edgeGroup style highlight) (Array.filter (not <<< marked) laid.edges)
        <> map (edgeGroup style highlight) (Array.filter marked laid.edges)
        <> map (stateGroup style laid highlight) laid.states
        <> map (labelGroup style laid highlight) laid.labels
    )
  where
  box = laid.viewBox
  marked e = isTaken highlight e || isPending highlight e
  initial = case laid.initialArrow of
    Nothing -> []
    Just arrow ->
      [ elem Path
          [ staticStr "d" ("M " <> show arrow.from.x <> " " <> show arrow.from.y <> " L " <> show arrow.to.x <> " " <> show arrow.to.y)
          , staticStr "fill" "none"
          , staticStr "stroke" style.ink
          , staticNum "stroke-width" 1.4
          , staticStr "class" "gbm-initial"
          ]
          []
      , elem Path
          [ staticStr "d" (arrowheadPathD arrow.to.x arrow.to.y (atan2 (arrow.to.y - arrow.from.y) (arrow.to.x - arrow.from.x)) 8.0)
          , staticStr "fill" style.ink
          ]
          []
      ]

isTaken :: Highlight -> PlacedEdge -> Boolean
isTaken highlight e = case highlight.taken of
  Just taken ->
    raw taken.from == e.transition.from && raw taken.to == e.transition.to
      && (e.transition.extra.kind == OnDeadline) == taken.deadline
  Nothing -> false

isPending :: Highlight -> PlacedEdge -> Boolean
isPending highlight e =
  isJust highlight.pending
    && e.transition.extra.kind == OnDeadline
    && maybe false (\current -> raw current == e.transition.from) highlight.current

raw :: StateId -> String
raw (StateId s) = s

kindName :: EdgeKind -> String
kindName = case _ of
  OnEvent -> "event"
  OnDeadline -> "deadline"
  OnRefusal -> "refusal"

edgeGroup :: Style -> Highlight -> PlacedEdge -> Tree
edgeGroup style highlight e =
  elem Group
    ( [ staticStr "class" ("gbm-edge gbm-edge--" <> kindName kind <> if e.disturbance then " gbm-edge--disturbance" else "")
      , staticStr "data-from" e.transition.from
      , staticStr "data-to" e.transition.to
      , staticStr "data-kind" (kindName kind)
      ]
        <> (if taken then [ staticStr "data-taken" "true" ] else [])
        <> (if pending then [ staticStr "data-pending" "true" ] else [])
        <> (if e.disturbance then [ staticStr "data-disturbance" "true" ] else [])
    )
    [ elem Path
        ( [ staticStr "d" (routePathD e.route)
          , staticStr "fill" "none"
          , staticStr "stroke" stroke
          , staticNum "stroke-width" width
          , staticStr "class" "gbm-edge-line"
          ]
            <> dash
        )
        []
    , elem Path
        [ staticStr "d" (arrowheadPathD e.tip.x e.tip.y e.angle (if taken then 11.0 else 8.0))
        , staticStr "fill" stroke
        ]
        []
    ]
  where
  kind = e.transition.extra.kind
  taken = isTaken highlight e
  pending = isPending highlight e
  stroke
    | taken || pending = style.ink
    | e.disturbance = style.faint
    | otherwise = style.muted
  width
    | taken = 3.0
    | pending = 2.0
    | e.disturbance = 1.3
    | otherwise = 1.4
  dash = case kind of
    OnDeadline -> [ staticStr "stroke-dasharray" "6 4" ]
    OnRefusal -> [ staticStr "stroke-dasharray" "2 3" ]
    OnEvent -> if e.disturbance then [ staticStr "stroke-dasharray" "1.5 3.5" ] else []

-- | A label: its edges' events, by id (terse, and what the artifact's rules
-- | name), and under a running deadline's, the host's words for it (its due
-- | time, say), in regular weight and tabular figures: the name is the
-- | edge's identity, the time a quantity. Lit when one of its edges is
-- | taken or pending.
labelGroup :: Style -> Laid -> Highlight -> PlacedLabel -> Tree
labelGroup style laid highlight label =
  elem Group
    ( [ staticStr "class" "gbm-label"
      , staticStr "data-kind" (kindName label.kind)
      , staticStr "data-edges" (joinWith " " (map (\e -> e.transition.from <> ">" <> e.transition.to) members))
      ]
        <> (if pending then [ staticStr "data-pending" "true" ] else [])
        <> (if taken then [ staticStr "data-taken" "true" ] else [])
    )
    ( [ line eventLine label.text (if lit then Bold else Regular) [ staticStr "class" "gbm-label-event" ] ]
        <> case pending, highlight.pending of
          true, Just words -> [ line pendingLine words Regular [ staticStr "class" "gbm-label-due", staticStr "font-variant-numeric" "tabular-nums" ] ]
          _, _ -> []
    )
  where
  members = Array.mapMaybe (\index -> laid.edges !! index) label.edges
  pending = Array.any (isPending highlight) members
  taken = Array.any (isTaken highlight) members
  lit = taken || pending
  box = label.box
  centreX = box.x + box.width / 2.0
  lineY index = box.y + laid.lineHeight * (toNumber index + 0.5)
  eventLine = 0
  pendingLine = 1
  line index words weight attrs =
    elem Text
      ( [ staticNum "x" centreX
        , staticNum "y" (lineY index)
        , staticStr "text-anchor" "middle"
        , staticStr "dominant-baseline" "central"
        , staticNum "font-size" laid.edgeFontSize
        , staticStr "font-family" style.fontFamily
        , staticStr "fill" (if lit then style.ink else style.muted)
        , staticStr "textContent" words
        ]
          <> (if weight == Bold then [ staticStr "font-weight" "700" ] else [])
          <> attrs
      )
      []

stateGroup :: Style -> Laid -> Highlight -> PlacedState -> Tree
stateGroup style laid highlight placed =
  elem Group
    ( [ staticStr "class" ("gbm-state" <> if current then " gbm-state--current" else "")
      , staticStr "data-state" placed.state.id
      ]
        <> (if current then [ staticStr "data-current" "true" ] else [])
    )
    ( [ elem Title [ staticStr "textContent" placed.state.label ] [] ]
        <> (if placed.state.isFinal then [ pill 4.0 [ staticStr "fill" "none", staticStr "stroke" style.ink, staticNum "stroke-width" 1.2 ] ] else [])
        <>
          [ pill 0.0
              [ staticStr "fill" (if current then style.ink else style.paper)
              , staticStr "stroke" style.ink
              , staticNum "stroke-width" (if current then 1.8 else 1.4)
              ]
          , elem Text
              ( [ staticNum "x" placed.centre.x
                , staticNum "y" placed.centre.y
                , staticStr "text-anchor" "middle"
                , staticStr "dominant-baseline" "central"
                , staticNum "font-size" laid.stateFontSize
                , staticStr "font-family" style.fontFamily
                , staticStr "fill" (if current then style.paper else style.ink)
                , staticStr "class" "gbm-state-name"
                , staticStr "textContent" placed.text
                ]
                  <> (if current then [ staticStr "font-weight" "700" ] else [])
              )
              []
          ]
    )
  where
  current = maybe false (\c -> raw c == placed.state.id) highlight.current
  b = placed.box
  pill grow attrs =
    elem Rect
      ( [ staticNum "x" (b.x - grow)
        , staticNum "y" (b.y - grow)
        , staticNum "width" (b.width + 2.0 * grow)
        , staticNum "height" (b.height + 2.0 * grow)
        , staticNum "rx" (b.height / 2.0 + grow)
        , staticStr "class" "gbm-pill"
        ]
          <> attrs
      )
      []

-- =============================================================================
-- The key
-- =============================================================================

-- | What a mark in the drawing means. Kept apart: what a state is (its
-- | name, in its pill), which state the machine is in (the pill filled), and
-- | how long until a deadline falls due (a time, under the deadline's name).
data KeyItem
  = KeyCurrent
  | KeyFinal
  | KeyTaken
  | KeyRunning
  | KeyDeadline
  | KeyEvent
  | KeyDisturbance

derive instance eqKeyItem :: Eq KeyItem

keyItems :: Array KeyItem
keyItems = [ KeyCurrent, KeyTaken, KeyRunning, KeyDeadline, KeyEvent, KeyDisturbance, KeyFinal ]

keyWords :: KeyItem -> String
keyWords = case _ of
  KeyCurrent -> "the state it is in"
  KeyFinal -> "a final state"
  KeyTaken -> "the move that brought it there"
  KeyRunning -> "a deadline running, and when it falls due"
  KeyDeadline -> "a deadline"
  KeyEvent -> "an event"
  KeyDisturbance -> "the disturbance, from any state"

keyName :: KeyItem -> String
keyName = case _ of
  KeyCurrent -> "current"
  KeyFinal -> "final"
  KeyTaken -> "taken"
  KeyRunning -> "running"
  KeyDeadline -> "deadline"
  KeyEvent -> "event"
  KeyDisturbance -> "disturbance"

-- | The key to the drawing, in as many columns of `keyItems` as fit `width`,
-- | each mark drawn as the drawing draws it. `fontSize` is its words'.
machineKey :: Style -> Number -> Number -> Tree
machineKey style fontSize width =
  elem SVG
    [ staticStr "viewBox" ("0 0 " <> show width <> " " <> show height)
    , staticNum "width" width
    , staticNum "height" height
    , staticStr "class" "gbm-key"
    , staticStr "role" "img"
    , staticStr "aria-label" ("Key: " <> joinWith "; " (map keyWords keyItems))
    ]
    (Array.mapWithIndex item keyItems)
  where
  swatch = 44.0
  rowHeight = fontSize * 1.9
  widest = foldl (\w i -> max w (textWidth Regular fontSize (keyWords i))) 0.0 keyItems
  columnWidth = swatch + 10.0 + widest + 24.0
  columns = max 1 (min (Array.length keyItems) (floor (width / columnWidth)))
  rows = (Array.length keyItems + columns - 1) / columns
  height = toNumber rows * rowHeight
  -- Down the columns, so the list reads in order.
  item index which =
    let
      column = index / rows
      row = index - column * rows
      x = toNumber column * columnWidth
      y = toNumber row * rowHeight + rowHeight / 2.0
    in
      elem Group [ staticStr "class" "gbm-key-item", staticStr "data-key" (keyName which) ]
        [ mark which x y
        , elem Text
            [ staticNum "x" (x + swatch + 10.0)
            , staticNum "y" y
            , staticStr "dominant-baseline" "central"
            , staticNum "font-size" fontSize
            , staticStr "font-family" style.fontFamily
            , staticStr "fill" style.ink
            , staticStr "textContent" (keyWords which)
            ]
            []
        ]
  line x y stroke width dash =
    elem Group []
      [ elem Path
          ( [ staticStr "d" ("M " <> show x <> " " <> show y <> " L " <> show (x + swatch - 6.0) <> " " <> show y)
            , staticStr "stroke" stroke
            , staticNum "stroke-width" width
            , staticStr "fill" "none"
            ]
              <> maybe [] (\d -> [ staticStr "stroke-dasharray" d ]) dash
          )
          []
      , elem Path [ staticStr "d" (arrowheadPathD (x + swatch) y 0.0 (if width > 2.5 then 11.0 else 8.0)), staticStr "fill" stroke ] []
      ]
  pill x y grow filled =
    elem Rect
      [ staticNum "x" (x + 4.0 - grow)
      , staticNum "y" (y - 8.0 - grow)
      , staticNum "width" (swatch - 8.0 + 2.0 * grow)
      , staticNum "height" (16.0 + 2.0 * grow)
      , staticNum "rx" (8.0 + grow)
      , staticStr "fill" (if filled then style.ink else "none")
      , staticStr "stroke" style.ink
      , staticNum "stroke-width" 1.4
      ]
      []
  mark which x y = case which of
    KeyCurrent -> pill x y 0.0 true
    KeyFinal -> elem Group [] [ pill x y 3.0 false, pill x y 0.0 false ]
    KeyTaken -> line x y style.ink 3.0 Nothing
    KeyRunning -> line x y style.ink 2.0 (Just "6 4")
    KeyDeadline -> line x y style.muted 1.4 (Just "6 4")
    KeyEvent -> line x y style.muted 1.4 Nothing
    KeyDisturbance -> line x y style.faint 1.3 (Just "1.5 3.5")

-- =============================================================================
-- Small things
-- =============================================================================

-- | The events on an edge, by id (`machineLayout` labels each edge with its
-- | events' ids).
eventsOf :: Transition EdgeExtra -> Array String
eventsOf t = Array.filter (_ /= "") (split (Pattern ", ") t.label)

fromUser :: Spec -> String -> Boolean
fromUser spec event = maybe false (\decl -> decl.source == FromUser) (find (\e -> e.id == EventId event) spec.events)
