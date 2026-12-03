-- | HTTP.jl, as far as this program uses it: routes, what a request
-- | carries, and an answer with a status. The same surface as the Python
-- | column's binding, so `Main` reads the same on both.
-- |
-- | The binding reads and writes text; it does not decide and it does not
-- | encode. A request is its query parameters and its body, as strings; an
-- | answer is a status and a JSON text the caller has already printed (with
-- | the codecs in `Grid.Api`).
module Server.Http
  ( App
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

foreign import data App :: Type

foreign import data Request :: Type

foreign import data Response :: Type

-- | A new application, refusing any request body over `maxBodyBytes` with
-- | a 413. Every failure it answers itself (no such route, wrong method, a
-- | body too large, an exception in a handler) is JSON of the shape
-- | `{ success: false, error }`, never an HTML page.
foreign import createAppImpl :: Fn2 String Int (Effect App)

createApp :: String -> Int -> Effect App
createApp name maxBodyBytes = runFn2 createAppImpl name maxBodyBytes

foreign import getImpl :: Fn3 App String (Request -> Effect Response) (Effect Unit)

get :: App -> String -> (Request -> Effect Response) -> Effect Unit
get app path handler = runFn3 getImpl app path handler

foreign import postImpl :: Fn3 App String (Request -> Effect Response) (Effect Unit)

post :: App -> String -> (Request -> Effect Response) -> Effect Unit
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

foreign import serveDirectoryImpl :: Fn2 App String (Effect Unit)

-- | Answer every GET (and HEAD) that no route claims from the files under a
-- | directory, as a plain static host does: a directory's page is its
-- | `index.html`, a directory asked for without its trailing slash is sent
-- | to it, and a file goes with its type and in byte ranges when asked
-- | (Safari plays no video without them). Nothing outside the directory is
-- | served. A path a route claims for another method stays that route's
-- | 405. As the Python column's `Server.Flask.serveDirectory`, and as
-- | there, the serving is the library's (`HTTP.fileserver`).
serveDirectory :: App -> String -> Effect Unit
serveDirectory app directory = runFn2 serveDirectoryImpl app directory

foreign import serveImpl :: Fn3 App String Int (Effect Unit)

-- | Serve the app on one interface and port, and block until the process is
-- | told to stop.
serve :: App -> String -> Int -> Effect Unit
serve app host port = runFn3 serveImpl app host port

-- | On Python, exit 0 on SIGTERM or SIGINT. Here it does nothing: Julia's
-- | own handling ends the process at once on either, with exit code 143 or
-- | 130 (columns/julia/README.md). Kept so `Main` reads as the Python one.
foreign import stopOnSignal :: Effect Unit
