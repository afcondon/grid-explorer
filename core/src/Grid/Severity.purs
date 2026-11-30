-- | The planner's judgement: which limits a state breaks, and how bad an
-- | outage is.
-- |
-- | This is the judgement the exhibit makes, so it is here and not in the
-- | solver. pandapower's `run_contingency` has a verdict of its own (a flag
-- | per outage, "causes overloading"); it is not used, because it charges an
-- | outage with every overload in the network, including the ones that were
-- | there with nothing out.
module Grid.Severity
  ( defaultLimits
  , loadingLevel
  , voltageLevel
  , chargedLoadingLevel
  , chargedVoltageLevel
  , outageSeverity
  ) where

import Prelude

import Data.Array (any, null)
import Data.Maybe (Maybe(..))
import Grid.Api (Limits, Overload, UnderVoltage)
import Grid.Types (Severity(..))

-- | 100 % of thermal rating is critical and 80 % a warning; 0.90 pu is
-- | critical and 0.95 pu a warning. Over-voltage is not checked. A
-- | violation the intact network already has is charged to an outage only
-- | if the outage makes it worse by more than 5 percentage points of
-- | loading, or 0.01 pu of voltage.
defaultLimits :: Limits
defaultLimits =
  { criticalLoadingPercent: 100.0
  , warningLoadingPercent: 80.0
  , criticalVoltagePu: 0.90
  , warningVoltagePu: 0.95
  , worseningMarginPercent: 5.0
  , worseningMarginPu: 0.01
  }

-- | The limit a loading crosses, if any.
loadingLevel :: Limits -> Number -> Maybe Severity
loadingLevel limits loading
  | loading > limits.criticalLoadingPercent = Just Critical
  | loading > limits.warningLoadingPercent = Just Warning
  | otherwise = Nothing

-- | The lower voltage limit a bus is under, if any.
voltageLevel :: Limits -> Number -> Maybe Severity
voltageLevel limits voltage
  | voltage < limits.criticalVoltagePu = Just Critical
  | voltage < limits.warningVoltagePu = Just Warning
  | otherwise = Nothing

-- | The level at which an outage is charged with a branch's loading: the
-- | level it crosses, if that is worse than the intact network's level for
-- | the same branch, or if the outage raised the loading by more than the
-- | margin. A branch with no flow intact (open, or in a dead island) counts
-- | as having no violation there.
chargedLoadingLevel :: Limits -> Maybe Number -> Number -> Maybe Severity
chargedLoadingLevel limits intact loading = case loadingLevel limits loading of
  Nothing -> Nothing
  Just level -> case intact of
    Nothing -> Just level
    Just before
      | worse (Just level) (loadingLevel limits before) -> Just level
      | loading - before > limits.worseningMarginPercent -> Just level
      | otherwise -> Nothing

chargedVoltageLevel :: Limits -> Maybe Number -> Number -> Maybe Severity
chargedVoltageLevel limits intact voltage = case voltageLevel limits voltage of
  Nothing -> Nothing
  Just level -> case intact of
    Nothing -> Just level
    Just before
      | worse (Just level) (voltageLevel limits before) -> Just level
      | before - voltage > limits.worseningMarginPu -> Just level
      | otherwise -> Nothing

-- | Is the first level strictly worse than the second? No level is the best.
worse :: Maybe Severity -> Maybe Severity -> Boolean
worse a b = rank a < rank b
  where
  rank = case _ of
    Just Critical -> 0
    Just Warning -> 1
    Just Safe -> 2
    Nothing -> 2

-- | The verdict on one outage.
-- |
-- | - A power flow that does not solve is critical: the network has no
-- |   steady state, which is worse than any particular overload.
-- | - Load cut off is critical. The N-1 criterion is that no single outage
-- |   interrupts supply; the model has no notion of a radial feeder a
-- |   planner has accepted.
-- | - A critical violation charged to the outage is critical.
-- | - A warning-level violation charged to it, or generation cut off, is a
-- |   warning. Cut-off generation is made up by the slack, without limit, so
-- |   whether it matters depends on reserve, which the model does not have.
outageSeverity
  :: { converged :: Boolean
     , overloads :: Array Overload
     , underVoltages :: Array UnderVoltage
     , loadLostMw :: Number
     , generationLostMw :: Number
     }
  -> Severity
outageSeverity outage
  | not outage.converged = Critical
  | outage.loadLostMw > 0.0 = Critical
  | any (\o -> o.level == Critical) outage.overloads = Critical
  | any (\u -> u.level == Critical) outage.underVoltages = Critical
  | not (null outage.overloads) = Warning
  | not (null outage.underVoltages) = Warning
  | outage.generationLostMw > 0.0 = Warning
  | otherwise = Safe
