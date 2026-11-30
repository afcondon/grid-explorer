-- | A toy power-flow solver, in PureScript, for the tests.
-- |
-- | Not physics. It is the smallest thing with the property a cascade needs:
-- | parallel paths share a fixed flow, so taking one out loads the others.
-- |
-- | The network it understands is a star. Every non-slack bus is fed directly
-- | from slack buses by a corridor of parallel branches. The bus's demand
-- | (less any shed load) splits equally over the corridor's closed branches.
-- | A branch's loading is its share over its rating. The bus voltage falls
-- | linearly with the per-branch flow: `1 - 0.0005 * share` per unit, so a
-- | branch carrying 120 MW leaves its bus at 0.94.
-- |
-- | It answers for every bus and every closed branch, energised or not; the
-- | simulation ignores what it says about de-energised ones.
module Test.Devices.ToySolver
  ( Ratings
  , toySolver
  , failingWhen
  ) where

import Prelude

import Data.Array as Array
import Data.Identity (Identity(..))
import Data.Int (toNumber)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set as Set
import Grid.Devices.Types (BranchId, Network, SolveResult(..), Solver, Topology)

-- | Each branch's rating, in MW.
type Ratings = Map BranchId Number

toySolver :: Network -> Ratings -> Solver Identity
toySolver network ratings topology = Identity (Solved { branches, buses })
  where
  open = Set.fromFoldable topology.openBranches
  shed = Set.fromFoldable topology.shedBuses
  slack = Set.fromFoldable (map _.id (Array.filter _.slack network.buses))

  closed = Array.filter (\b -> not (Set.member b.id open)) network.branches

  corridorOf bus = Array.filter
    (\b -> (b.toBus == bus && Set.member b.fromBus slack) || (b.fromBus == bus && Set.member b.toBus slack))
    closed

  shareAt bus = case Array.find (\b -> b.id == bus) network.buses of
    Nothing -> 0.0
    Just decl ->
      let
        lines = Array.length (corridorOf bus)
        served = decl.demandMw - (if Set.member bus shed then decl.sheddableMw else 0.0)
      in
        if lines == 0 then 0.0 else served / toNumber lines

  buses = map
    ( \b ->
        { bus: b.id
        , voltagePu: if b.slack then 1.0 else 1.0 - 0.0005 * shareAt b.id
        }
    )
    network.buses

  branches = map
    ( \b ->
        let
          fed = if Set.member b.fromBus slack then b.toBus else b.fromBus
          rating = fromMaybe 100.0 (Map.lookup b.id ratings)
        in
          { branch: b.id, loadingPercent: 100.0 * shareAt fed / rating }
    )
    closed

-- | A solver that fails to converge on any topology the predicate picks out,
-- | and otherwise answers as the one it wraps.
failingWhen :: (Topology -> Boolean) -> String -> Solver Identity -> Solver Identity
failingWhen diverges why solver topology =
  if diverges topology then Identity (NotSolved why) else solver topology
