-- | What the page itself keeps. The wire types are not here: they come from
-- | `Grid.Api` and `Grid.Types`, the package the API is compiled from.
module GE.Types where

-- | Application phase. `NoApi`: nothing answers at /api (the hosted copy of
-- | the site, a static server, or the API not started); `GE.Data.Loader`'s
-- | `Unreachable` says exactly when. `Error`: something answered, badly.
data AppPhase
  = Loading
  | NoApi
  | Error String
  | Ready
