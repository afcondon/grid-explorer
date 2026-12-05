-- | What the exhibit's pages share: the header with its three tabs, and on
-- | the Stepper (whose visible name is "The Relays") the badge that says it
-- | is a replay of the demo.
-- |
-- | Two words, used the same way on every page: **the demo** is the program
-- | run on your own machine, whose page is the Lab: the Python demo
-- | (PureScript compiled by Pythia, beside pandapower) or the Julia demo
-- | (compiled by Jurist, beside PowerModels.jl); **the replay** is the website's
-- | stand-in for it, the Stepper, which visitors read as "The Relays": the
-- | same PureScript compiled to JavaScript, stepping through a solver's
-- | recorded answers. There are two replays, one a demo (`Replay`):
-- | pandapower's answers at `/py/stepper/`, PowerModels' at `/jl/stepper/`.
-- | The module, the URL and the check names keep "Stepper"; only the words
-- | on the page changed.
-- |
-- | Each page is its own directory (`/py/stepper/`, `/jl/stepper/`,
-- | `/lab/`; the two replays share one bundle); the overview is the site's root, a hub with
-- | the two doors, `/py/` and `/jl/`. The links are relative, so the
-- | pages work wherever the directory is served from.
module GE.Shell
  ( Page(..)
  , Replay(..)
  , replayFromName
  , replayLanguage
  , replaySolver
  , replayRun
  , replayLab
  , replayAbsent
  , masthead
  , mastheadWith
  , labInstallUrl
  , repositoryUrl
  , pythonArchiveUrl
  , juliaArchiveUrl
  , replayBadge
  ) where

import Prelude

import Data.Maybe (Maybe(..))
import Halogen.HTML as HH
import Halogen.HTML.Properties as HP

data Page
  = Overview
  | Stepper Replay
  | Lab

derive instance eqPage :: Eq Page

-- | Whose recorded power flows a replay answers from, which is also which
-- | demo it stands in for: the Python demo's pandapower (`/py/stepper/`) or
-- | the Julia demo's PowerModels.jl (`/jl/stepper/`). The page's HTML says
-- | which it is (`data-replay` on `#app`); everything the app says about
-- | the language and the solver follows from it.
data Replay
  = OfPandapower
  | OfPowerModels

derive instance eqReplay :: Eq Replay

-- | A replay from the name its page gives it.
replayFromName :: String -> Maybe Replay
replayFromName = case _ of
  "pandapower" -> Just OfPandapower
  "powermodels" -> Just OfPowerModels
  _ -> Nothing

-- | The language of the demo a replay stands in for.
replayLanguage :: Replay -> String
replayLanguage = case _ of
  OfPandapower -> "Python"
  OfPowerModels -> "Julia"

-- | The solver whose answers were recorded, as prose names it.
replaySolver :: Replay -> String
replaySolver = case _ of
  OfPandapower -> "pandapower"
  OfPowerModels -> "PowerModels"

-- | How the demo a replay stands in for is built and started.
replayRun :: Replay -> String
replayRun = case _ of
  OfPandapower -> "make, then make run"
  OfPowerModels -> "make, then make run-julia"

-- | What to add when a replay's files are not beside its page. PowerModels'
-- | recording is made only where Julia is installed (`make
-- | stepper-data-julia`), so a copy of the site built without Julia has
-- | the page and not the recording.
replayAbsent :: Replay -> String
replayAbsent = case _ of
  OfPandapower -> ""
  OfPowerModels -> ". This replay's recording is made where Julia is installed; a copy of the site built without Julia has none. The published one is at https://grid-explorer.hylograph.net/jl/stepper/"

-- | The Lab, from a replay's page.
replayLab :: Replay -> String
replayLab replay = home (Stepper replay) <> "lab/"

-- | The site's root, from a page: the Lab is one directory down, a replay
-- | two, under its demo's door.
home :: Page -> String
home = case _ of
  Stepper _ -> "../../"
  _ -> "../"

-- | A replay's own address, from the site's root.
replayPath :: Replay -> String
replayPath = case _ of
  OfPandapower -> "py/stepper/"
  OfPowerModels -> "jl/stepper/"

-- | The repository, public.
repositoryUrl :: String
repositoryUrl = "https://github.com/afcondon/grid-explorer"

-- | The ready-to-run archives of the current release, as both front doors
-- | link them (`check/page.mjs` holds these to the doors' own links).
releaseUrl :: String
releaseUrl = repositoryUrl <> "/releases/download/v1.0.0/"

pythonArchiveUrl :: String
pythonArchiveUrl = releaseUrl <> "grid-explorer-python-v1.0.0.tar.gz"

juliaArchiveUrl :: String
juliaArchiveUrl = releaseUrl <> "grid-explorer-julia-v1.0.0.tar.gz"

-- | Where the instructions for running the Lab locally are.
labInstallUrl :: String
labInstallUrl = repositoryUrl <> "#build-check-run"

-- | The header every page carries: the exhibit's name and the three tabs,
-- | the current one marked. The Stepper's carries the replay badge between
-- | them, so the badge takes no line of its own.
masthead :: forall w i. Page -> HH.HTML w i
masthead current = mastheadWith current []

-- | The header with a page's own small items after the badge: the
-- | Stepper's "About", which reopens its opening panel.
mastheadWith :: forall w i. Page -> Array (HH.HTML w i) -> HH.HTML w i
mastheadWith current extras =
  HH.header [ HP.class_ (HH.ClassName "ge-masthead") ]
    ( [ HH.a [ HP.class_ (HH.ClassName "ge-masthead-name"), HP.href (home current) ] [ HH.text "Grid Explorer" ] ]
        <> ( case current of
              Stepper replay -> [ replayBadge replay ]
              _ -> []
          )
        <> extras
        <> [ pages ]
    )
  where
  -- The replay the Relays tab leads to: a replay's own page is itself;
  -- from the other pages, pandapower's.
  relays = case current of
    Stepper replay -> replay
    _ -> OfPandapower

  pages =
    HH.nav [ HP.class_ (HH.ClassName "ge-pages"), HP.attr (HH.AttrName "aria-label") "Pages" ]
      [ tab Overview (home current) "Overview"
      , tab (Stepper relays) (home current <> replayPath relays) "The Relays"
      , tab Lab (home current <> "lab/") "Lab"
      ]

  tab page href label =
    HH.a
      ( [ HP.href href
        , HP.class_ (HH.ClassName (if page == current then "ge-page-tab ge-page-tab--current" else "ge-page-tab"))
        , HP.id ("tab-" <> pageName page)
        ]
          <> (if page == current then [ HP.attr (HH.AttrName "aria-current") "page" ] else [])
      )
      [ HH.text label ]

-- | The Stepper is not the demo, and says so: one short statement and one
-- | link down the same page, to the section on how the replay works
-- | (`#how`, static HTML after the app in the replay's `index.html`). In the
-- | landing page's accent, it fades in a moment after the page opens (at
-- | once with reduced motion) and stays. It is in the page from the first
-- | render, only transparent, so its arrival moves nothing (`ge.css`,
-- | `.ge-badge`).
replayBadge :: forall w i. Replay -> HH.HTML w i
replayBadge replay =
  HH.p [ HP.class_ (HH.ClassName "ge-badge"), HP.id "replay-badge" ]
    [ HH.strong_ [ HH.text ("A replay: no " <> replayLanguage replay <> " is running here.") ]
    , HH.text " "
    , HH.a [ HP.href "#how" ] [ HH.text "How this works" ]
    ]

pageName :: Page -> String
pageName = case _ of
  Overview -> "overview"
  Stepper _ -> "stepper"
  Lab -> "lab"
