-- | Where each bus of case30 is drawn: the single-line diagram's fixed
-- | coordinates, as page data.
-- |
-- | Laid out by hand, not computed. The network has a conventional drawing,
-- | and a force layout of it moved every time the page loaded. This one was
-- | made so that no two branches cross (none do), and so that the three
-- | zones pandapower's case30 assigns its buses to (its `bus.zone` column)
-- | sit in three regions: zone 1 across the top, zone 2 bottom left, zone 3
-- | bottom right.
-- |
-- | **Ids are pandapower's, from 0**, the same numbers the API, its README
-- | and every request use. MATPOWER's bus n is bus n − 1 here. The page labels a
-- | bus or a line with its id and nothing else, so a label and an id never
-- | disagree.
-- |
-- | Coordinates are in the diagram's own units: the SVG's `viewBox` is
-- | `diagramWidth` × `diagramHeight`, and the browser scales it to its box,
-- | so the drawing is never clipped, whatever the window.
module GE.Diagram.Layout
  ( Point
  , Side(..)
  , Anchor
  , Zone(..)
  , zoneLabel
  , Placement
  , diagramWidth
  , diagramHeight
  , placements
  , placementOf
  , zoneRegions
  ) where

import Prelude

import Data.Array (find)
import Data.Maybe (Maybe)
import Grid.Types (BusId(..))

type Point = { x :: Number, y :: Number }

-- | Which side of its bus bar a symbol or a label goes on.
data Side = Above | Below | LeftOf | RightOf

derive instance eqSide :: Eq Side

-- | Where a source or a load hangs off its bar: on which side, and how far
-- | from the bar's middle along it (the bar is 46 wide). Placed by hand, so
-- | that no symbol sits on a branch.
type Anchor = { side :: Side, along :: Number }

-- | case30's zones, as pandapower's `bus.zone` gives them.
data Zone = Zone1 | Zone2 | Zone3

derive instance eqZone :: Eq Zone

zoneLabel :: Zone -> String
zoneLabel = case _ of
  Zone1 -> "Zone 1"
  Zone2 -> "Zone 2"
  Zone3 -> "Zone 3"

-- | One bus on the diagram: where its bar is, which zone it belongs to, and
-- | where its label and its generator and load symbols go, chosen so they do
-- | not sit on a branch.
type Placement =
  { bus :: BusId
  , at :: Point
  , zone :: Zone
  , label :: Side
  , source :: Anchor
  , load :: Anchor
  }

diagramWidth :: Number
diagramWidth = 1040.0

diagramHeight :: Number
diagramHeight = 720.0

placementOf :: BusId -> Maybe Placement
placementOf bus = find (\placement -> placement.bus == bus) placements

placements :: Array Placement
placements =
  [ -- Zone 1: the slack, the generator at bus 1, and the 5-7-27 corridor.
    place 0 110.0 80.0 Zone1 LeftOf usual belowRight
  , place 1 290.0 80.0 Zone1 RightOf usual belowRight
  , place 2 110.0 190.0 Zone1 LeftOf usual belowRight
  , place 3 250.0 210.0 Zone1 LeftOf usual belowRight
  , place 4 430.0 80.0 Zone1 Above usual belowRight
  , place 5 430.0 210.0 Zone1 Below usual belowRight
  , place 6 540.0 130.0 Zone1 Above usual belowRight
  , place 7 650.0 150.0 Zone1 Above usual (under 0.0)
  , place 8 560.0 300.0 Zone1 LeftOf usual belowRight
  , place 10 680.0 300.0 Zone1 RightOf usual belowRight
  , place 27 800.0 210.0 Zone1 RightOf usual belowRight
  -- Zone 2: the bus-11 star and the 14-17-18-19 chain.
  , place 11 250.0 370.0 Zone2 RightOf usual belowRight
  , place 12 110.0 370.0 Zone2 LeftOf usual belowRight
  , place 13 120.0 480.0 Zone2 LeftOf usual (under (-11.0))
  , place 14 250.0 500.0 Zone2 Above usual { side: RightOf, along: 0.0 }
  , place 15 380.0 430.0 Zone2 Above usual belowRight
  , place 16 490.0 450.0 Zone2 Above usual belowRight
  , place 17 320.0 580.0 Zone2 LeftOf usual belowRight
  , place 18 420.0 600.0 Zone2 Below usual belowRight
  , place 19 520.0 560.0 Zone2 RightOf usual belowRight
  , place 22 250.0 660.0 Zone2 Below { side: LeftOf, along: 0.0 } belowRight
  -- Zone 3: bus 9's star, and the 24-26 ring out to 25, 28 and 29.
  , place 9 610.0 430.0 Zone3 Above usual (under 0.0)
  , place 20 740.0 410.0 Zone3 RightOf usual belowRight
  , place 21 740.0 520.0 Zone3 RightOf { side: LeftOf, along: 0.0 } belowRight
  , place 23 740.0 640.0 Zone3 RightOf usual belowRight
  , place 24 860.0 580.0 Zone3 Below usual belowRight
  , place 25 970.0 580.0 Zone3 RightOf usual belowRight
  , place 26 860.0 430.0 Zone3 Below { side: LeftOf, along: 0.0 } belowRight
  , place 28 970.0 370.0 Zone3 RightOf usual belowRight
  , place 29 970.0 480.0 Zone3 RightOf usual belowRight
  ]
  where
  place id x y zone label source load = { bus: BusId id, at: { x, y }, zone, label, source, load }
  -- A source above the bar's left end, a load below its right end.
  usual = { side: Above, along: -11.0 }
  belowRight = under 11.0
  under along = { side: Below, along }

-- | The background region of each zone, drawn under the network.
zoneRegions :: Array { zone :: Zone, x :: Number, y :: Number, width :: Number, height :: Number }
zoneRegions =
  [ { zone: Zone1, x: 40.0, y: 24.0, width: 820.0, height: 312.0 }
  , { zone: Zone2, x: 40.0, y: 346.0, width: 525.0, height: 360.0 }
  , { zone: Zone3, x: 575.0, y: 346.0, width: 455.0, height: 360.0 }
  ]
