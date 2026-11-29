-- | What the page itself keeps. The wire types are not here: they come from
-- | `Grid.Api` and `Grid.Types`, the package the API is compiled from.
module GE.Types where

-- | Application phase
data AppPhase
  = Loading
  | Error String
  | Ready
