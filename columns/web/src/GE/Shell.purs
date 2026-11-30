-- | What the exhibit's pages share: the header with its three tabs.
-- |
-- | Each page is its own directory with its own bundle (`/stepper/`,
-- | `/lab/`); the overview is the site's root. The links are relative, so the
-- | pages work wherever the directory is served from.
module GE.Shell
  ( Page(..)
  , masthead
  , labInstallUrl
  ) where

import Prelude

import Halogen.HTML as HH
import Halogen.HTML.Properties as HP

data Page
  = Overview
  | Stepper
  | Lab

derive instance eqPage :: Eq Page

-- | Where the instructions for running the Lab locally are.
labInstallUrl :: String
labInstallUrl = "https://github.com/afcondon/grid-explorer#build-check-run"

-- | The header every page carries: the exhibit's name and the three tabs,
-- | the current one marked.
masthead :: forall w i. Page -> HH.HTML w i
masthead current =
  HH.header [ HP.class_ (HH.ClassName "ge-masthead") ]
    [ HH.a [ HP.class_ (HH.ClassName "ge-masthead-name"), HP.href "../" ] [ HH.text "Grid Explorer" ]
    , HH.nav [ HP.class_ (HH.ClassName "ge-pages"), HP.attr (HH.AttrName "aria-label") "Pages" ]
        [ tab Overview "../" "Overview"
        , tab Stepper "../stepper/" "Stepper"
        , tab Lab "../lab/" "Lab"
        ]
    ]
  where
  tab page href label =
    HH.a
      ( [ HP.href href
        , HP.class_ (HH.ClassName (if page == current then "ge-page-tab ge-page-tab--current" else "ge-page-tab"))
        , HP.id ("tab-" <> pageName page)
        ]
          <> (if page == current then [ HP.attr (HH.AttrName "aria-current") "page" ] else [])
      )
      [ HH.text label ]

pageName :: Page -> String
pageName = case _ of
  Overview -> "overview"
  Stepper -> "stepper"
  Lab -> "lab"
