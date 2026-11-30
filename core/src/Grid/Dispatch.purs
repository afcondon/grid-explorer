-- | What a load factor means: the operating point it describes.
-- |
-- | Every load's P and Q is multiplied by the factor. So is every
-- | generator's set-point, clamped to the generator's limits where the case
-- | gives them. The slack (the external grid) has no set-point: it supplies
-- | the difference, which is now the losses plus whatever the limits held
-- | back, rather than a third of the load.
-- |
-- | This is a pro-rata dispatch, not an economic one. case30 ships a cost
-- | table of zeros, so there is no merit order to follow, and scaling the
-- | case's own dispatch keeps its shape. Until November 2026 the factor
-- | scaled load and nothing else (the decision sat in the solver's foreign
-- | file): the generators held their full-load set-points at every factor
-- | and the slack absorbed 31.9 MW at 0.7, which no operator would run.
module Grid.Dispatch
  ( operatingPoint
  , withBranchesOut
  , withBusesShed
  ) where

import Prelude

import Data.Array (elem, filter)
import Data.Maybe (maybe)
import Data.Newtype (unwrap)
import Grid.Solver (BranchElement, CaseData, SolveSpec)
import Grid.Types (BusId, LoadFactor)

-- | The intact network at a load factor.
operatingPoint :: CaseData -> LoadFactor -> SolveSpec
operatingPoint caseData loadFactor =
  { caseName: caseData.name
  , loads: map scaleLoad caseData.loads
  , generators: map scaleGenerator (filter _.inService caseData.generators)
  , branchesOut: []
  }
  where
  factor = unwrap loadFactor
  scaleLoad load =
    { index: load.index
    , bus: load.bus
    , pMw: load.pMw * factor
    , qMvar: load.qMvar * factor
    , inService: load.inService
    }
  scaleGenerator generator =
    { index: generator.index
    , pMw: clamp' generator.minPMw generator.maxPMw (generator.pMw * factor)
    }
  clamp' lower upper p = maybe identity min upper (maybe identity max lower p)

-- | The same operating point with these branches open.
withBranchesOut :: Array BranchElement -> SolveSpec -> SolveSpec
withBranchesOut branches spec = spec { branchesOut = branches }

-- | The same operating point with every load at these buses disconnected.
withBusesShed :: Array BusId -> SolveSpec -> SolveSpec
withBusesShed buses spec = spec { loads = map shed spec.loads }
  where
  shed load
    | elem load.bus buses = load { inService = false }
    | otherwise = load
