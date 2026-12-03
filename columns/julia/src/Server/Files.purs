-- | Reading a file, which is all the server does with the file system: the
-- | device artifacts, once, at start-up.
module Server.Files
  ( readTextFile
  ) where

import Effect (Effect)
import Effect.Uncurried (EffectFn1, runEffectFn1)

foreign import readTextFileImpl :: EffectFn1 String String

-- | The whole file as UTF-8 text. A file that is missing or unreadable
-- | stops the program with the operating system's reason.
readTextFile :: String -> Effect String
readTextFile = runEffectFn1 readTextFileImpl
