-- | Connectivity over the in-service network.
-- |
-- | Breadth-first search, components, degree and diameter over the bus
-- | graph. The native reference answers the same questions with networkx,
-- | and the two must agree. Whether graph arithmetic that a library does well
-- | should be ours at all is an open question (see the README); for now it is
-- | what the cascade uses to find islands.
module Grid.Graph
  ( Adjacency
  , adjacencyFrom
  , reachableFrom
  , islandedBuses
  , components
  , degrees
  , diameter
  ) where

import Prelude

import Data.Array (filter, snoc, uncons)
import Data.Array as Array
import Data.Foldable (foldl, maximum)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set (Set)
import Data.Set as Set
import Data.Tuple (Tuple(..))
import Grid.Types (BusId)

-- | Undirected adjacency: every bus present, so an isolated one is its own
-- | component rather than absent.
type Adjacency = Map BusId (Set BusId)

-- | Build adjacency from branch endpoints. Only in-service branches should be
-- | passed in: see `Grid.Types.inServiceEdges`.
adjacencyFrom :: Array BusId -> Array { from :: BusId, to :: BusId } -> Adjacency
adjacencyFrom busIds edges = foldl addEdge empty edges
  where
  empty = Map.fromFoldable (map (\b -> Tuple b Set.empty) busIds)
  addEdge adj e = link e.from e.to (link e.to e.from adj)
  link a b = Map.alter (Just <<< Set.insert b <<< fromMaybe Set.empty) a

neighboursOf :: Adjacency -> BusId -> Set BusId
neighboursOf adj b = fromMaybe Set.empty (Map.lookup b adj)

-- | Breadth-first closure from a set of roots.
reachableFrom :: Adjacency -> Array BusId -> Set BusId
reachableFrom adj roots = go (Set.fromFoldable roots) roots
  where
  go seen frontier = case uncons frontier of
    Nothing -> seen
    Just { head: b, tail } ->
      let
        fresh = filter (\n -> not (Set.member n seen))
                       (Set.toUnfoldable (neighboursOf adj b))
      in
        go (foldl (flip Set.insert) seen fresh) (tail <> fresh)

-- | Buses with no path to any slack bus. These are what a cascade has cut
-- | adrift; their load is lost.
islandedBuses :: Adjacency -> Array BusId -> Array BusId -> Array BusId
islandedBuses adj slackBuses allBuses =
  filter (\b -> not (Set.member b live)) allBuses
  where
  live = reachableFrom adj slackBuses

-- | Connected components, as arrays of bus ids.
components :: Adjacency -> Array BusId -> Array (Array BusId)
components adj allBuses = go allBuses Set.empty []
  where
  go remaining seen acc = case Array.head (filter (\b -> not (Set.member b seen)) remaining) of
    Nothing -> acc
    Just b ->
      let
        comp = reachableFrom adj [ b ]
      in
        go remaining (Set.union seen comp) (snoc acc (Set.toUnfoldable comp))

degrees :: Adjacency -> Array Int
degrees adj = map Set.size (Array.fromFoldable (Map.values adj))

-- | Shortest-path depths from one bus, by breadth-first layering.
depthsFrom :: Adjacency -> BusId -> Map BusId Int
depthsFrom adj root = go (Map.singleton root 0) [ root ]
  where
  go depths frontier = case uncons frontier of
    Nothing -> depths
    Just { head: b, tail } ->
      let
        d = fromMaybe 0 (Map.lookup b depths)
        fresh = filter (\n -> not (Map.member n depths))
                       (Set.toUnfoldable (neighboursOf adj b))
        depths' = foldl (\m n -> Map.insert n (d + 1) m) depths fresh
      in
        go depths' (tail <> fresh)

-- | Longest shortest-path, taken as the maximum over components so a split
-- | network still reports a meaningful figure rather than nothing.
diameter :: Adjacency -> Array BusId -> Int
diameter adj allBuses =
  fromMaybe 0 (maximum (map componentDiameter (components adj allBuses)))
  where
  componentDiameter comp = fromMaybe 0 (maximum (map eccentricity comp))
  eccentricity root =
    fromMaybe 0 (maximum (Array.fromFoldable (Map.values (depthsFrom adj root))))
