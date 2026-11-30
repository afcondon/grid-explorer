# pandapower: `run_contingency` can name a branch's own outage as its worst case

Not filed. Found by `native/compare.py` (the hand-written N-1 loop disagreed
with the library's summary) and reported by the review of 30 November 2026,
R2.

## What was needed

For each branch, the highest loading it reaches under any single outage, and
which outage causes it. `pandapower.contingency.run_contingency` returns that
as `max_loading_percent`, `cause_element` and `cause_index` per element.

## What happens

With case30 at load factor 2.0 (loads and generator set-points doubled,
set-points clamped to their limits), the summary says line 0 is loaded most,
121.25 %, when line 0 itself is out. A loop by hand gives the same 121.25 %
with line 1 out. A line that is out carries nothing; the cause is wrong.

```
$ python upstream/pandapower-run-contingency-cause.py
pandapower 3.5.6
summary, line 0: max 121.25 cause line 0
by hand, line 0: max 121.25 with line 1 out
```

The script is plain pandapower, about twenty lines, no other dependency.
Across case30's load factors 0.1 to 3.0 (every tenth), the summary names a
branch's own outage at 13 of 30 of them, from 1.4 up (`compare.py --sweep`
prints this as an INFO line).

## Why

`_update_contingency_results` (pandapower 3.5.6, `contingency/contingency.py`,
around line 392):

```python
max_mask = val > contingency_results[element].get("max_loading_percent", np.full_like(val, -1))
if np.any(max_mask):
    contingency_results[element]["cause_index"][max_mask] = cause_index
    contingency_results[element]["cause_element"][max_mask] = cause_element
...
np.fmax(val, stored_max, out=stored_max, where=in_service & ~np.isnan(val))
```

1. `cause_index` starts as `np.empty_like(...)`: uninitialised memory
   (line 113).
2. On the first outage (line 0 out), line 0's loading is NaN, so
   `NaN > -1` is False: its cause is not set, and its stored maximum stays
   NaN (the `fmax` is masked by `in_service`).
3. On the second outage, `val > NaN` is False for line 0 whatever `val` is,
   so its cause is still not set, while `fmax` does take the new value as
   the maximum.
4. From then on the comparison works. So if the second outage is the one
   that gives line 0 its maximum, the maximum is right and the cause is
   whatever was in the uninitialised array (here 0, the branch itself).

A fix: initialise the stored maximum to `-inf` rather than leaving it NaN,
or compare with `np.fmax` semantics (`~(val <= stored)` where stored is NaN),
and initialise `cause_index` to `-1` rather than `np.empty_like`.

## What was done here instead

The summary is not read. Our `contingency_evaluation_function` hook copies
each outage's results into a row; `Grid.Contingency` folds the rows into
each branch's worst case and cause, in PureScript, never counting a branch
in the row where it is the one out. `compare.py --sweep` diffs that against
the hand loop at every load factor the API serves, and checks that the
library's maxima agree with ours everywhere and its causes agree except
where it names the branch itself.
