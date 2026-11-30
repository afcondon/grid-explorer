-- | What the page itself keeps. The wire types are not here: they come from
-- | `Grid.Api` and `Grid.Types`, the package the API is compiled from.
module GE.Types where

-- | Application phase. `NoApi`: the page is served without the API it
-- | needs (a static copy, or the API is down).
data AppPhase
  = Loading
  | NoApi
  | Error String
  | Ready
