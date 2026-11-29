-- | Flask, as far as this program uses it: routes, what a request carries,
-- | and an answer with a status.
-- |
-- | The binding reads; it does not decide. A parameter is reported as absent,
-- | malformed or present, and what to do about each is the caller's business
-- | (`Grid.Request`). It used to fall back silently to a default on anything
-- | it could not parse, which is how `loadFactor=nan` reached the solver.
module Server.Flask
  ( Flask
  , Request
  , Response
  , Param(..)
  , createApp
  , get
  , getWith
  , post
  , jsonify
  , jsonifyStatus
  , paramNumber
  , bodyIntArray
  , serve
  , stopOnSignal
  ) where

import Prelude

import Data.Function.Uncurried (Fn2, Fn3, Fn5, runFn2, runFn3, runFn5)
import Effect (Effect)

foreign import data Flask :: Type

foreign import data Request :: Type

foreign import data Response :: Type

-- | What a request says about one parameter.
data Param a
  = Absent
  | Malformed String
  | Present a

-- | A new application. Every failure it answers itself (no such route, wrong
-- | method, an exception in a handler) is JSON of the shape
-- | `{ success: false, error }`, never an HTML page.
foreign import createApp :: String -> Effect Flask

foreign import getImpl :: Fn3 Flask String (Effect Response) (Effect Unit)

get :: Flask -> String -> Effect Response -> Effect Unit
get app path handler = runFn3 getImpl app path handler

foreign import getWithImpl :: Fn3 Flask String (Request -> Effect Response) (Effect Unit)

-- | A GET route whose handler sees the request.
getWith :: Flask -> String -> (Request -> Effect Response) -> Effect Unit
getWith app path handler = runFn3 getWithImpl app path handler

foreign import postImpl :: Fn3 Flask String (Request -> Effect Response) (Effect Unit)

post :: Flask -> String -> (Request -> Effect Response) -> Effect Unit
post app path handler = runFn3 postImpl app path handler

-- | Answer 200 with a value as JSON. A number that is not finite stops the
-- | answer (it becomes a 500): NaN and Infinity are not JSON.
foreign import jsonify :: forall a. a -> Response

foreign import jsonifyStatusImpl :: forall a. Fn2 Int a Response

-- | Answer with a status of the caller's choosing.
jsonifyStatus :: forall a. Int -> a -> Response
jsonifyStatus status a = runFn2 jsonifyStatusImpl status a

foreign import paramNumberImpl
  :: Fn5 (Param Number) (String -> Param Number) (Number -> Param Number) Request String (Param Number)

-- | A number from the query string, or failing that from a field of a JSON
-- | body. `Present` may carry NaN or an infinity if that is what was sent:
-- | whether that is acceptable is not this module's decision.
paramNumber :: Request -> String -> Param Number
paramNumber req key = runFn5 paramNumberImpl Absent Malformed Present req key

foreign import bodyIntArrayImpl
  :: Fn5 (Param (Array Int)) (String -> Param (Array Int)) (Array Int -> Param (Array Int)) Request String (Param (Array Int))

-- | An array of whole numbers from a field of a JSON body. `3.0` is a whole
-- | number; `3.5`, `"3"` and `true` are malformed.
bodyIntArray :: Request -> String -> Param (Array Int)
bodyIntArray req key = runFn5 bodyIntArrayImpl Absent Malformed Present req key

foreign import serveImpl :: Fn3 Flask String Int (Effect Unit)

-- | Serve the app on one interface and port, and block until the process is
-- | told to stop. The server is a production WSGI server, not Flask's
-- | development one.
serve :: Flask -> String -> Int -> Effect Unit
serve app host port = runFn3 serveImpl app host port

-- | Exit 0 on SIGTERM or SIGINT, from now on. Call it first, so that a stop
-- | during a slow start-up is still a clean one.
foreign import stopOnSignal :: Effect Unit
