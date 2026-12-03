# Grid Explorer: one command builds it from source.
#
#   make          the Python environment, the API (PureScript -> Python), the
#                 analysis on JavaScript (the test column), the two pages
#                 (Stepper and Lab), and the Stepper's recorded power flows
#   make check    the device machines (conformance vectors and the scenario
#                 differential, Node against Python), the analysis on JavaScript
#                 against the Python run, the API against its native reference,
#                 the Stepper's every recorded run replayed in JavaScript against
#                 the Python answers, then both pages in a headless browser
#   make run      both processes in the foreground, on the ports below
#
# Nothing built is committed. purepy comes from a Pythia checkout: by default
# the sibling one, built there with `stack build`.

PYTHIA   ?= ../../purescript-backends/purescript-python
PUREPY   ?= stack exec --stack-yaml $(abspath $(PYTHIA))/stack.yaml purepy --
API_PORT ?= 3033
WEB_PORT ?= 3034

.PHONY: all env api node web stepper-data check check-devices check-js check-api check-stepper check-page check-landing check-julia-case run clean

all: env api node web stepper-data

env:
	uv sync --frozen

api:
	cd columns/python && spago build
	cd columns/python && rm -rf output-py && $(PUREPY) output output-py
	@./bin/purepy-revision.sh $(PYTHIA) columns/python/output-py/PUREPY_REVISION

node:
	cd columns/node && spago build

# Two pages, two bundles, one stylesheet copied beside each so that each
# page's directory is complete on its own (the Stepper is served as static
# files; see README, "The Stepper").
web:
	cd columns/web && npm ci --silent
	cd columns/web && spago build
	cd columns/web && spago bundle -p grid-explorer-web --module GE.Main --outfile public/lab/bundle.js --minify
	cd columns/web && spago bundle -p grid-explorer-web --module GE.Stepper.Main --outfile public/stepper/bundle.js --minify
	cp columns/web/style/ge.css columns/web/public/lab/ge.css
	cp columns/web/style/ge.css columns/web/public/stepper/ge.css

# The Stepper's data: the device artifacts as they are, and pandapower's
# answers to every power flow the Stepper's scenarios ask for, recorded under
# purepy (check/record_stepper.py). A build product, not committed; it needs
# pandapower to rebuild. The answers each scenario gave go to
# build/stepper-expected/ for check-stepper.
stepper-data:
	@mkdir -p build columns/web/public/stepper/data/machines
	cp devices/machines/*.json columns/web/public/stepper/data/machines/
	.venv/bin/python check/record_stepper.py columns/web/public/stepper/data build/stepper-expected

check: check-devices check-js check-api check-stepper check-page check-landing check-julia-case

# The protection devices on their own (devices/README.md): each machine's
# conformance vectors generated on Node and on Python and compared with the
# committed ones, then the scenarios against the toy solver, Node against
# Python, line for line. The first builds the package; the second reuses it.
check-devices:
	cd devices && PYTHIA=$(abspath $(PYTHIA)) PUREPY="$(PUREPY)" ./check-vectors.sh
	cd devices && ./check-differential.sh --skip-build

# The same analysis source on two backends: record the scenarios against
# pandapower under purepy, replay the solver's answers to the JavaScript
# build, and require the same answers, byte for byte.
check-js:
	@mkdir -p build
	.venv/bin/python check/record.py build/transcript.json
	node columns/node/run.mjs build/transcript.json devices/machines

check-api:
	.venv/bin/python native/compare.py
	.venv/bin/python native/compare.py --sweep
	.venv/bin/python native/compare.py --check-independence
	.venv/bin/python check/api.py

# The Stepper: every recorded run replayed by the page's own compiled
# JavaScript, byte for byte against Python's answers; then the page, served
# by a plain static file server with no API, in a headless browser.
check-stepper:
	node check/stepper-replay.mjs
	cd check && npm ci --silent
	node check/stepper.mjs

check-page:
	cd check && npm ci --silent
	node check/page.mjs

# The Julia column's network is pandapower's case30, exported once and
# committed (columns/julia/case/). Needs pandapower, not Julia.
check-julia-case:
	.venv/bin/python columns/julia/case/export.py --check

# The landing page: static, so plain file checks.
check-landing:
	node check/landing.mjs

run:
	@trap 'kill 0' INT TERM; \
	GE_API_PORT=$(API_PORT) .venv/bin/python columns/python/output-py & \
	GE_WEB_PORT=$(WEB_PORT) GE_API_PORT=$(API_PORT) node serve.mjs & \
	wait

clean:
	rm -rf .venv columns/python/output columns/python/output-py columns/python/.spago \
	  columns/web/output columns/web/.spago columns/web/node_modules \
  columns/web/public/lab/bundle.js columns/web/public/lab/ge.css \
  columns/web/public/stepper/bundle.js columns/web/public/stepper/ge.css columns/web/public/stepper/data \
	  columns/node/output columns/node/.spago check/node_modules build \
	  devices/output devices/output-py devices/.spago
