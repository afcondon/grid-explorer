-- | Flask, as far as this program uses it: routes, what a request carries,
-- | and an answer with a status.
-- |
-- | The binding reads and writes text; it does not decide and it does not
-- | encode. A request is its query parameters and its body, as strings; an
-- | answer is a status and a JSON text the caller has already printed (with
-- | the codecs in `Grid.Api`). It used to walk PureScript values in Python,
-- | knowing that records are dicts, to turn them into JSON.
module Server.Flask
  ( Flask
  , Request
  , Response
  , createApp
  , get
  , post
  , respond
  , queryParam
  , body
  , serveDirectory
  , serve
  , stopOnSignal
  ) where

import Prelude

import Data.Function.Uncurried (Fn2, Fn3, Fn4, runFn2, runFn3, runFn4)
import Data.Maybe (Maybe(..))
import Effect (Effect)

foreign import data Flask :: Type

foreign import data Request :: Type

foreign import data Response :: Type

-- | A new application, refusing any request body over `maxBodyBytes` with
-- | a 413. Every failure it answers itself (no such route, wrong method, a
-- | body too large, an exception in a handler) is JSON of the shape
-- | `{ success: false, error }`, never an HTML page.
foreign import createAppImpl :: Fn2 String Int (Effect Flask)

createApp :: String -> Int -> Effect Flask
createApp name maxBodyBytes = runFn2 createAppImpl name maxBodyBytes

foreign import getImpl :: Fn3 Flask String (Request -> Effect Response) (Effect Unit)

get :: Flask -> String -> (Request -> Effect Response) -> Effect Unit
get app path handler = runFn3 getImpl app path handler

foreign import postImpl :: Fn3 Flask String (Request -> Effect Response) (Effect Unit)

post :: Flask -> String -> (Request -> Effect Response) -> Effect Unit
post app path handler = runFn3 postImpl app path handler

foreign import respondImpl :: Fn2 Int String Response

-- | Answer with a status and a JSON text, sent as `application/json`.
respond :: Int -> String -> Response
respond status text = runFn2 respondImpl status text

foreign import queryParamImpl :: Fn4 (Maybe String) (String -> Maybe String) Request String (Maybe String)

-- | A query parameter, as sent.
queryParam :: Request -> String -> Maybe String
queryParam req key = runFn4 queryParamImpl Nothing Just req key

-- | The request body as text, empty if there is none. A body that is not
-- | UTF-8 reads as empty.
foreign import body :: Request -> String

foreign import serveDirectoryImpl :: Fn2 Flask String (Effect Unit)

-- | Answer every GET (and HEAD) that no route claims from the files under a
-- | directory, as a plain static host does: a directory's page is its
-- | `index.html`, a directory asked for without its trailing slash is sent
-- | to it, and a file goes with its type and in byte ranges when asked
-- | (Safari plays no video without them). Nothing outside the directory is
-- | served. A path a route claims for another method stays that route's
-- | 405. This is how the ready-to-run bundles serve the pages and the API
-- | from one process, with no `serve.mjs`.
serveDirectory :: Flask -> String -> Effect Unit
serveDirectory app directory = runFn2 serveDirectoryImpl app directory

foreign import serveImpl :: Fn3 Flask String Int (Effect Unit)

-- | Serve the app on one interface and port, and block until the process is
-- | told to stop. The server is a production WSGI server, not Flask's
-- | development one.
serve :: Flask -> String -> Int -> Effect Unit
serve app host port = runFn3 serveImpl app host port

-- | Exit 0 on SIGTERM or SIGINT, from now on. Call it first, so that a stop
-- | during a slow start-up is still a clean one.
foreign import stopOnSignal :: Effect Unit
