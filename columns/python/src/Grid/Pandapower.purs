-- | The solver the Python column supplies: pandapower, behind four foreign
-- | calls that each take a JSON description and answer JSON.
-- |
-- | The JSON is encoded and decoded here with the codecs in `Grid.Solver`,
-- | so the foreign file never sees a PureScript value, only `Json`, which on
-- | this backend is the native value (Pythia ADR-0005). An answer that does
-- | not decode is a fault in the seam and stops the request with a 500.
module Grid.Pandapower
  ( solver
  ) where

import Prelude

import Data.Argonaut.Core (Json)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Effect (Effect)
import Effect.Exception (throw)
import Effect.Uncurried (EffectFn1, runEffectFn1)
import Grid.Solver (Solver, caseDataCodec, flowsCodec, solveResultCodec, solveSpecCodec, sweepResultCodec, sweepSpecCodec)
import Grid.Types (caseNameCodec)

foreign import describeImpl :: EffectFn1 Json Json

foreign import solveImpl :: EffectFn1 Json Json

foreign import flowsImpl :: EffectFn1 Json Json

foreign import sweepImpl :: EffectFn1 Json Json

solver :: Solver Effect
solver =
  { describe: call "describe" describeImpl caseNameCodec caseDataCodec
  , solve: call "solve" solveImpl solveSpecCodec solveResultCodec
  , flows: call "flows" flowsImpl solveSpecCodec flowsCodec
  , sweep: call "sweep" sweepImpl sweepSpecCodec sweepResultCodec
  }

call :: forall a b. String -> EffectFn1 Json Json -> CA.JsonCodec a -> CA.JsonCodec b -> a -> Effect b
call operation foreignCall requestCodec responseCodec request = do
  answer <- runEffectFn1 foreignCall (CA.encode requestCodec request)
  case CA.decode responseCodec answer of
    Left err -> throw ("the solver's answer to " <> operation <> " does not decode: " <> CA.printJsonDecodeError err)
    Right decoded -> pure decoded
