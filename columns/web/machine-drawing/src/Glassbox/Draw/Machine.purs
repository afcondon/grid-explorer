-- | A Glassbox machine as a HATS tree.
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
-- | - **The layout** is Hylograph's state-machine layout
-- |   (`DataViz.Layout.StateMachine`), with the tree strategy: states placed
-- |   as the shortest-path tree from the initial state, depth reading left to
-- |   right (`treeStrategy`, through `Glassbox.Draw.describe` and
-- |   `inducedFrom`).
-- | - **The drawing** is this module: a pill per state (two for a final
-- |   one), a curve per edge with its arrowhead and its event, an arrow into
-- |   the initial state. What the run says is laid on top as a `Highlight`:
-- |   the current state lit, the transition just taken marked, and the
-- |   deadline the current state is waiting on labelled.
-- |
-- | It depends on Glassbox and Hylograph only, so it can move to
-- | `glassbox-draw` as it is.
module Glassbox.Draw.Machine
  ( Style
  , defaultStyle
  , Highlight
  , Taken
  , noHighlight
  , configured
  , edgesUnder
  , machineLayout
  , machineTree
  ) where

import Prelude

import Data.Array (concatMap, find)
import Data.Array as Array
import Data.Maybe (Maybe(..), isJust, maybe)
import Data.String (Pattern(..), joinWith, split)
import Data.Tuple (Tuple(..), snd)
import DataViz.Layout.StateMachine (LayoutTransition, StateMachineLayout, LayoutState, arrowheadPathD, defaultConfig, initialArrowPathD, layoutWithConfig, transitionPathD, treeStrategy)
import Glassbox.Conformance (worldsFor)
import Glassbox.Draw (EdgeExtra, StateExtra, describe, inducedFrom)
import Glassbox.Edges (Edge, EdgeKind(..), edgesOf, merge)
import Glassbox.Spec (ConfigId, EventId(..), EventSource(..), Spec, StateId(..), Value)
import Hylograph.HATS (Tree, elem, staticNum, staticStr)
import Hylograph.Internal.Element.Types (ElementType(..))

-- | Colours and type. The defaults are a light, restrained palette: ink for
-- | what is lit, grey for the rest.
type Style =
  { ink :: String
  , muted :: String
  , faint :: String
  , paper :: String
  , fontFamily :: String
  , stateFontSize :: Number
  , edgeFontSize :: Number
  }

defaultStyle :: Style
defaultStyle =
  { ink: "#1d1f23"
  , muted: "#6b717b"
  , faint: "#b9bec6"
  , paper: "#ffffff"
  , fontFamily: "\"Helvetica Neue\", Helvetica, Arial, system-ui, sans-serif"
  , stateFontSize: 12.0
  , edgeFontSize: 10.0
  }

-- | A transition the machine has just taken. `deadline` says whether a
-- | deadline fired it, which picks the edge when an event and a deadline
-- | both lead from one state to another.
type Taken = { from :: StateId, to :: StateId, deadline :: Boolean }

-- | What a run says about the machine at one moment.
-- |
-- | - `current`: the state it is in, lit.
-- | - `taken`: the transition that brought it there, marked.
-- | - `pending`: words for the deadline the current state is waiting on
-- |   (when it falls due, say), set on that deadline's edge.
type Highlight =
  { current :: Maybe StateId
  , taken :: Maybe Taken
  , pending :: Maybe String
  }

noHighlight :: Highlight
noHighlight = { current: Nothing, taken: Nothing, pending: Nothing }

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

-- | The machine laid out as the tree a run experiences: depth from the
-- | initial state, left to right.
machineLayout :: Spec -> StateMachineLayout StateExtra EdgeExtra
machineLayout spec = layoutWithConfig config (treeStrategy (inducedFrom described root)) described
  where
  edges = edgesUnder spec
  -- `describe` labels an edge with its events' labels, which are sentences;
  -- the drawing labels it with their ids, which are terse and are what the
  -- rules name. `describe` keeps the edges' order.
  labelled = describe spec edges
  described = labelled
    { transitions = Array.zipWith (\edge t -> t { label = joinWith ", " (map rawEvent edge.events) }) edges labelled.transitions }
  rawEvent (EventId e) = e
  root = case spec.initial of
    StateId s -> s
  config = defaultConfig
    { stateRadiusX = 50.0
    , stateRadiusY = 15.0
    , margin = 28.0
    , selfLoopRadius = 22.0
    , initialArrowLength = 22.0
    , parallelSeparation = 18.0
    , minPairedCurvature = 16.0
    , labelOffset = 9.0
    , edgeCurvature = 0.1
    }

-- | The drawing. `stateText` turns a state's label into the words drawn in
-- | it (a long label can be shortened; the full one is the state's title).
-- |
-- | Each state is a group with `data-state` (its id) and, when lit,
-- | `data-current`; each edge a group with `data-from`, `data-to`,
-- | `data-kind` and, when marked, `data-taken` or `data-pending`. So a page
-- | or a check can read what is drawn without reading geometry.
machineTree :: Style -> (String -> String) -> Spec -> Highlight -> StateMachineLayout StateExtra EdgeExtra -> Tree
machineTree style stateText spec highlight laid =
  elem SVG
    [ staticStr "viewBox" (show laid.originX <> " " <> show laid.originY <> " " <> show laid.width <> " " <> show laid.height)
    , staticStr "preserveAspectRatio" "xMidYMid meet"
    , staticStr "class" "gbm-machine"
    , staticStr "role" "img"
    , staticStr "aria-label" spec.title
    , staticStr "data-machine" spec.id
    ]
    ( [ elem Path
          [ staticStr "d" (initialArrowPathD laid.initialArrow initialLength)
          , staticStr "fill" "none"
          , staticStr "stroke" style.ink
          , staticNum "stroke-width" 1.2
          ]
          []
      , elem Path
          [ staticStr "d" (arrowheadPathD (laid.initialArrow.x + initialLength) laid.initialArrow.y laid.initialArrow.angle 7.0)
          , staticStr "fill" style.ink
          ]
          []
      ]
        -- Quiet edges first, then the marked ones, so a marked edge is never
        -- drawn under another; states last, over every edge.
        <> map (edgeGroup style spec highlight) (Array.filter (not <<< marked) laid.transitions)
        <> map (edgeGroup style spec highlight) (Array.filter marked laid.transitions)
        <> map (stateGroup style stateText highlight) laid.states
    )
  where
  marked t = isTaken highlight t || isPending highlight t
  -- The layout leaves `initialArrowLength` (22) before the initial state;
  -- the arrow stops short of it by its offset.
  initialLength = 19.0

isTaken :: Highlight -> LayoutTransition EdgeExtra -> Boolean
isTaken highlight t = case highlight.taken of
  Just taken ->
    raw taken.from == t.transition.from && raw taken.to == t.transition.to
      && (t.transition.extra.kind == OnDeadline) == taken.deadline
  Nothing -> false

isPending :: Highlight -> LayoutTransition EdgeExtra -> Boolean
isPending highlight t =
  isJust highlight.pending
    && t.transition.extra.kind == OnDeadline
    && maybe false (\current -> raw current == t.transition.from) highlight.current

raw :: StateId -> String
raw (StateId s) = s

edgeGroup :: Style -> Spec -> Highlight -> LayoutTransition EdgeExtra -> Tree
edgeGroup style spec highlight t =
  elem Group
    ( [ staticStr "class" ("gbm-edge gbm-edge--" <> kindName)
      , staticStr "data-from" t.transition.from
      , staticStr "data-to" t.transition.to
      , staticStr "data-kind" kindName
      ]
        <> (if taken then [ staticStr "data-taken" "true" ] else [])
        <> (if pending then [ staticStr "data-pending" "true" ] else [])
    )
    [ elem Path
        ( [ staticStr "d" (transitionPathD path)
          , staticStr "fill" "none"
          , staticStr "stroke" stroke
          , staticNum "stroke-width" width
          ]
            <> dash
        )
        []
    , elem Path
        [ staticStr "d" (arrowheadPathD path.endX path.endY path.angle (if taken then 9.0 else 7.0))
        , staticStr "fill" stroke
        ]
        []
    , elem Text
        ( [ staticNum "x" path.labelX
          , staticNum "y" path.labelY
          , staticStr "text-anchor" "middle"
          , staticStr "dominant-baseline" "middle"
          , staticNum "font-size" style.edgeFontSize
          , staticStr "font-family" style.fontFamily
          , staticStr "fill" (if taken || pending then style.ink else style.muted)
          , staticStr "paint-order" "stroke"
          , staticStr "stroke" style.paper
          , staticNum "stroke-width" 3.0
          , staticStr "stroke-linejoin" "round"
          , staticStr "textContent" label
          ]
            <> (if taken || pending then [ staticStr "font-weight" "700" ] else [])
        )
        []
    ]
  where
  path = t.path
  kind = t.transition.extra.kind
  taken = isTaken highlight t
  pending = isPending highlight t
  kindName = case kind of
    OnEvent -> "event"
    OnDeadline -> "deadline"
    OnRefusal -> "refusal"

  -- An edge only something outside the machine can cause (an event whose
  -- source is the user: a disturbance) is drawn faint: it is not part of
  -- what the machine does by itself.
  external = kind == OnEvent && Array.all fromUser (eventsOf t)
  fromUser event = maybe false (\decl -> decl.source == FromUser) (find (\e -> e.id == EventId event) spec.events)

  stroke
    | taken || pending = style.ink
    | external = style.faint
    | otherwise = style.muted
  width
    | taken = 2.6
    | pending = 1.8
    | otherwise = 1.1
  dash = case kind of
    OnDeadline -> [ staticStr "stroke-dasharray" "5 3" ]
    OnRefusal -> [ staticStr "stroke-dasharray" "2 3" ]
    OnEvent -> if external then [ staticStr "stroke-dasharray" "1.5 3" ] else []

  -- The events, by id: terse, and what the artifact's rules name. An edge
  -- of the disturbance is not labelled: it leads from every state to one,
  -- and its style says what it is.
  label = if external then "" else case kind of
    OnDeadline -> joinWith ", " (eventsOf t) <> maybe "" (\words -> " · " <> words) (if pending then highlight.pending else Nothing)
    _ -> joinWith ", " (eventsOf t)

-- | The events on an edge, by id (`machineLayout` labels each edge with its
-- | events' ids).
eventsOf :: LayoutTransition EdgeExtra -> Array String
eventsOf t = split (Pattern ", ") t.transition.label

stateGroup :: Style -> (String -> String) -> Highlight -> LayoutState StateExtra -> Tree
stateGroup style stateText highlight placed =
  elem Group
    ( [ staticStr "class" ("gbm-state" <> if current then " gbm-state--current" else "")
      , staticStr "data-state" placed.state.id
      ]
        <> (if current then [ staticStr "data-current" "true" ] else [])
    )
    ( [ elem Title [ staticStr "textContent" placed.state.label ] [] ]
        <> (if placed.state.isFinal then [ pill 4.0 [ staticStr "fill" "none", staticStr "stroke" edgeColour, staticNum "stroke-width" 1.0 ] ] else [])
        <>
          [ pill 0.0
              [ staticStr "fill" (if current then style.ink else style.paper)
              , staticStr "stroke" edgeColour
              , staticNum "stroke-width" (if current then 1.6 else 1.2)
              ]
          , elem Text
              ( [ staticNum "x" p.cx
                , staticNum "y" p.cy
                , staticStr "text-anchor" "middle"
                , staticStr "dominant-baseline" "central"
                , staticNum "font-size" style.stateFontSize
                , staticStr "font-family" style.fontFamily
                , staticStr "fill" (if current then style.paper else style.ink)
                , staticStr "textContent" (stateText placed.state.label)
                ]
                  <> (if current then [ staticStr "font-weight" "700" ] else [])
              )
              []
          ]
    )
  where
  p = placed.position
  current = maybe false (\c -> raw c == placed.state.id) highlight.current
  edgeColour = style.ink
  pill grow attrs =
    elem Rect
      ( [ staticNum "x" (p.cx - p.rx - grow)
        , staticNum "y" (p.cy - p.ry - grow)
        , staticNum "width" (2.0 * (p.rx + grow))
        , staticNum "height" (2.0 * (p.ry + grow))
        , staticNum "rx" (p.ry + grow)
        ]
          <> attrs
      )
      []

