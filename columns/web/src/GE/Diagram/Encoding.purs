-- | The diagram's encodings: which visual channel carries which number.
-- |
-- | One channel, one meaning, everywhere on the page:
-- |
-- | - **Line colour is loading**, % of thermal rating: grey while it is
-- |   unremarkable, then amber from the 80 % warning limit and red from the
-- |   100 % critical limit, so only what is near a limit draws the eye.
-- |   Which loading (now, or the worst under N-1) is the page's switch.
-- | - **Line weight is the verdict on taking that line out** (N-1): thin
-- |   safe, medium warning, heavy critical.
-- | - **Bus fill is voltage**, per unit, on one purple ramp: the lower the
-- |   voltage, the darker, from 1.05 pu down to 0.88 pu. A different hue
-- |   family from loading, so the two never read as one scale. Only the low
-- |   side is checked anywhere (N-1 at 0.95 and 0.90, the shedding relay at
-- |   0.92), so the ramp spends its range there, not on over-voltage.
-- | - **A bus under a voltage limit says so apart from its fill**: one bar
-- |   under it below the warning limit, two below the critical one
-- |   (`voltageState`). The fill is the quantity; the bars are the state.
-- | - **Shape is identity**: a bar is a bus, a circle a generator, a square
-- |   the external grid, an arrow a load.
-- | - **State is drawn apart from quantity**: an open breaker is a broken
-- |   line, a de-energised element is hollow or dotted, and a protection
-- |   device that is doing something says so in words beside its line or bus.
-- |   Focus (what is pointed at or selected) is a dark halo; everything it
-- |   does not involve fades.
module GE.Diagram.Encoding
  ( loadingColour
  , loadingStops
  , voltageColour
  , voltageDomain
  , VoltageState(..)
  , voltageState
  , voltageStateLabel
  , severityWidth
  , unratedWidth
  , deadColour
  , openColour
  , ink
  , mutedInk
  , focusInk
  , paper
  ) where

import Prelude

import Data.Array (find, last, zip, drop)
import Data.Maybe (Maybe(..), maybe)
import Data.Tuple (Tuple(..))
import Grid.Types (Severity(..))
import Grid.Severity (defaultLimits)
import Hylograph.Scale (interpolatePurples, interpolateRgb)

ink :: String
ink = "#1d1f23"

mutedInk :: String
mutedInk = "#6b717b"

focusInk :: String
focusInk = "#1d1f23"

paper :: String
paper = "#ffffff"

-- | De-energised: no colour, because there is no quantity.
deadColour :: String
deadColour = "#c3c7cd"

-- | An open line: no quantity either, but a definite state, so darker than
-- | a dead one and drawn dashed.
openColour :: String
openColour = "#6b717b"

-- | Loading in % of rating, and the colour at each stop. The page draws its
-- | legend from the same stops.
loadingStops :: Array { at :: Number, colour :: String }
loadingStops =
  [ { at: 0.0, colour: "#cfd4da" }
  , { at: 60.0, colour: "#7c8794" }
  , { at: 80.0, colour: "#e3a21a" }
  , { at: 100.0, colour: "#d1352b" }
  , { at: 130.0, colour: "#6e0f0f" }
  ]

-- | WORKAROUND, upstream/HYLOGRAPH-GAPS.md, gap D: `Hylograph.Scale` has no scale
-- | from a numeric domain with several stops to colours, so this walks the
-- | stops and interpolates between two with `interpolateRgb`.
loadingColour :: Number -> String
loadingColour percent =
  case find (\(Tuple _ upper) -> percent <= upper.at) (zip loadingStops (drop 1 loadingStops)) of
    Just (Tuple lower upper) ->
      interpolateRgb lower.colour upper.colour (clamp01 ((percent - lower.at) / (upper.at - lower.at)))
    Nothing -> maybe "#6e0f0f" _.colour (last loadingStops)

clamp01 :: Number -> Number
clamp01 t = max 0.0 (min 1.0 t)

-- | The voltage ramp's ends, in per unit, clamped beyond them. The low end
-- | sits under the critical limit (0.90) so that 0.912 pu (bus 7 with line 9
-- | out at 0.70) and 0.95 pu are far apart on it.
voltageDomain :: { low :: Number, high :: Number }
voltageDomain = { low: 0.88, high: 1.05 }

-- | Light at the high end, dark at the low one. The ramp starts a little
-- | into the scheme, so that the highest voltage still reads against white.
voltageColour :: Number -> String
voltageColour pu = interpolatePurples (0.12 + 0.88 * (1.0 - clamp01 ((pu - voltageDomain.low) / (voltageDomain.high - voltageDomain.low))))

-- | Where a voltage stands against N-1's limits (`Grid.Severity.defaultLimits`,
-- | the limits every N-1 answer is judged by): at or above the warning
-- | limit, below it, or below the critical one.
data VoltageState = WithinLimits | BelowWarning | BelowCritical

derive instance eqVoltageState :: Eq VoltageState

voltageState :: Number -> VoltageState
voltageState pu
  | pu < defaultLimits.criticalVoltagePu = BelowCritical
  | pu < defaultLimits.warningVoltagePu = BelowWarning
  | otherwise = WithinLimits

voltageStateLabel :: VoltageState -> String
voltageStateLabel = case _ of
  WithinLimits -> "within"
  BelowWarning -> "below-warning"
  BelowCritical -> "below-critical"

severityWidth :: Severity -> Number
severityWidth = case _ of
  Safe -> 2.0
  Warning -> 4.5
  Critical -> 7.5

-- | A line when no N-1 verdict is drawn (the protection view).
unratedWidth :: Number
unratedWidth = 3.0
