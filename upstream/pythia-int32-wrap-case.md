# Pythia: a real program where unbounded `Int` and JavaScript's 32-bit `Int` disagreed

Not filed. Evidence for the open `INT32-WRAP` decision in Pythia's
`CLAUDE.md` (whether purepy should wrap `Int` at 32 bits as the JavaScript
backend does). It is a case, not a change: Pythia was not modified.

## The program

The Grid Explorer's protection simulation (`devices/src/Grid/Devices/
Simulation.purs`, FFI-free) runs on both backends and is held to identical
output by a differential test. When a relay enters a state with a deadline,
the alarm falls due at:

```purescript
due = now + max 0 (round (alarm.after * millisecondsPerUnit))   -- Int
```

`after` came from a request (`dead-time-ms`, a JSON number). The API
accepted any non-negative finite value.

## What happened

With `dead-time-ms: 2147483000` (just under 2^31 ms, about 24.8 days), case30,
line 9 out, shedding off:

- **JavaScript.** `Data.Int.round` clamps to 2^31 − 1, and `now + …` (2000 +
  2147483000) wraps to a negative number. The reclose alarm is due *before*
  the trip that set it, so it fires at once, at 2.000 s: the line recloses
  the instant it trips.
- **Python (purepy).** `round` and `+` are unbounded. The alarm is due at
  2,147,485,000 ms, beyond the ten-minute horizon, so the run stops with
  `horizon-reached`, the line open and not reclosed.

Same source, same input, two different protection outcomes. Found by the
review of 30 November 2026 (R3), driving the JS build from `devices/output`
directly; the differential test did not catch it because none of its
scenarios used a setting that large.

## A minimal reproduction

```purescript
module Main where
import Prelude
import Data.Int (round)
import Effect.Console (logShow)

main = logShow (2000 + round 2147483000.0)
-- JS (purs):   -2147482296
-- Python (purepy): 2147485000
```

## What it argues

Not that purepy is wrong: the PureScript `Int` is documented as 32-bit on
JS and Pythia has chosen, so far, not to emulate that. It is that a program
written and tested on JS can silently depend on the wrap (or, as here, on
never reaching it), and the two runtimes then give different behaviour, not
merely different numbers. Either purepy wraps, or programs meant to run on
both must keep `Int` arithmetic below 2^31 themselves.

## What was done here instead

Every setting a request may give is bounded (`core/src/Grid/Protection.purs`,
`settingRules`): delays from 0 to an hour, reclose attempts from 0 to 10 and
whole, thresholds from 0 to 1000 %. The largest due time is then 600 000 ms
(the horizon) + 3 600 000 ms = 4 200 000 ms, five hundred times under 2^31;
the API refuses to start if the horizon is ever raised so far that this
fails. The JS replay (`Grid.Scenarios`) and `compare.py --sweep` both run
every relay at those bounds, and both runtimes agree byte for byte there.
