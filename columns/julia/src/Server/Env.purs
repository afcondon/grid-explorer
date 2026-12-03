-- | The process environment, read at start-up.
-- |
-- | A supervisor has to be able to say which port and which interface a
-- | service takes, so neither is written into the program.
module Server.Env
  ( envInt
  , envString
  ) where

import Effect (Effect)
import Effect.Uncurried (EffectFn2, runEffectFn2)

foreign import envIntImpl :: EffectFn2 String Int Int

-- | An integer from the environment, or the fallback when the variable is
-- | unset. A value that is set but is not an integer stops the program: a
-- | service that silently takes a default port is worse than one that fails.
envInt :: String -> Int -> Effect Int
envInt = runEffectFn2 envIntImpl

foreign import envStringImpl :: EffectFn2 String String String

envString :: String -> String -> Effect String
envString = runEffectFn2 envStringImpl
