-- | What the exhibit's pages share: the header with its three tabs, and on
-- | the Stepper (whose visible name is "The Relays") the badge that says it
-- | is a replay of the demo.
-- |
-- | Two words, used the same way on every page: **the demo** is the program
-- | run on your own machine, whose page is the Lab: the Python demo
-- | (PureScript compiled by Pythia, beside pandapower) or the Julia demo
-- | (compiled by Jurist, beside PowerModels.jl); **the replay** is the website's
-- | stand-in for it, the Stepper, which visitors read as "The Relays": the
-- | same PureScript compiled to JavaScript, stepping through pandapower's
-- | recorded answers. The module, the URL and the check names keep
-- | "Stepper"; only the words on the page changed.
-- |
-- | Each page is its own directory with its own bundle (`/stepper/`,
-- | `/lab/`); the overview is the site's root, a hub with the two doors,
-- | `/py/` and `/jl/`. The links are relative, so the
-- | pages work wherever the directory is served from.
module GE.Shell
  ( Page(..)
  , masthead
  , mastheadWith
  , labInstallUrl
  , repositoryUrl
  , pythonArchiveUrl
  , juliaArchiveUrl
  , replayBadge
  ) where

import Prelude

import Halogen.HTML as HH
import Halogen.HTML.Properties as HP

data Page
  = Overview
  | Stepper
  | Lab

derive instance eqPage :: Eq Page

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
    ( [ HH.a [ HP.class_ (HH.ClassName "ge-masthead-name"), HP.href "../" ] [ HH.text "Grid Explorer" ] ]
        <> (if current == Stepper then [ replayBadge ] else [])
        <> extras
        <> [ pages ]
    )
  where
  pages =
    HH.nav [ HP.class_ (HH.ClassName "ge-pages"), HP.attr (HH.AttrName "aria-label") "Pages" ]
      [ tab Overview "../" "Overview"
      , tab Stepper "../stepper/" "The Relays"
      , tab Lab "../lab/" "Lab"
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
-- | (`#how`, static HTML after the app in `stepper/index.html`). In the
-- | landing page's accent, it fades in a moment after the page opens (at
-- | once with reduced motion) and stays. It is in the page from the first
-- | render, only transparent, so its arrival moves nothing (`ge.css`,
-- | `.ge-badge`).
replayBadge :: forall w i. HH.HTML w i
replayBadge =
  HH.p [ HP.class_ (HH.ClassName "ge-badge"), HP.id "replay-badge" ]
    [ HH.strong_ [ HH.text "A replay: no Python is running here." ]
    , HH.text " "
    , HH.a [ HP.href "#how" ] [ HH.text "How this works" ]
    ]

pageName :: Page -> String
pageName = case _ of
  Overview -> "overview"
  Stepper -> "stepper"
  Lab -> "lab"
