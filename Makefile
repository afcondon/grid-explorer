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
#   make bundles  the ready-to-run archives, Python and Julia, in dist/
#                 (README, "Run it without building it"); `make check` packs
#                 and checks them too
#
# Nothing built is committed. purepy comes from a Pythia checkout: by default
# the sibling one, built there with `stack build`.
#
# The Julia column (columns/julia, PowerModels.jl in pandapower's place) is
# built and checked only where `julia` runs; elsewhere its targets say SKIP
# and the rest builds and checks as before. purejl comes from a Jurist
# checkout (JURIST), built there with `stack build`; Julia's packages are
# pinned by columns/julia/Manifest.toml.

PYTHIA   ?= ../../purescript-backends/purescript-python
PUREPY   ?= stack exec --stack-yaml $(abspath $(PYTHIA))/stack.yaml purepy --
API_PORT ?= 3033
WEB_PORT ?= 3034
JURIST   ?= ../../purescript-backends/purescript-julia
PUREJL   ?= stack exec --stack-yaml $(abspath $(JURIST))/stack.yaml purejl --
JULIA    ?= julia
JULIA_API_PORT ?= 3035
JULIA_WEB_PORT ?= 3036
# Julia here, or the reason the Julia column is skipped.
JULIA_MISSING = $(shell command -v $(JULIA) >/dev/null 2>&1 || echo "no '$(JULIA)' on PATH (make JULIA=/path/to/julia)")
SKIP_JULIA = echo "SKIP  the Julia column: $(JULIA_MISSING). Nothing else needs it."
# The bundles' version: the git description of the commit they are built
# from (a tag where there is one, else the short hash), `-dirty` if the
# working tree has changes.
VERSION  ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo unknown)
DIST     ?= dist

.PHONY: bundles bundle-python bundle-julia check-bundles check-bundle-python check-bundle-julia all env api node web stepper-data stepper-data-julia julia julia-build check check-devices check-js check-api check-stepper check-stepper-julia check-page check-landing check-julia-case check-julia check-julia-replay check-julia-vectors check-julia-api run run-julia clean

all: env api node web stepper-data julia stepper-data-julia

env:
	uv sync --frozen

api:
	cd columns/python && spago build
	cd columns/python && rm -rf output-py && $(PUREPY) output output-py
	@./bin/purepy-revision.sh $(PYTHIA) columns/python/output-py/PUREPY_REVISION

node:
	cd columns/node && spago build

# The Julia column: the same core and api compiled by purejl, PowerModels.jl
# instantiated from the committed Manifest.
julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else $(MAKE) --no-print-directory julia-build; fi

julia-build:
	cd columns/julia && spago build
	rm -rf columns/julia/output-jl
	cd columns/julia && $(PUREJL) output output-jl
	@./bin/purejl-revision.sh $(JURIST) columns/julia/output-jl/PUREJL_REVISION
	$(JULIA) --project=columns/julia -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'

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

# The Julia replay's data (/jl/stepper/): the same device artifacts, and
# PowerModels' answers to the same power flows, recorded under purejl
# (check/record_stepper_julia.sh). A build product, not committed; it needs
# Julia to rebuild, and a build without Julia has none: the page says so.
# The answers each run gave on Julia go to build/stepper-expected-julia/ for
# check-stepper-julia.
stepper-data-julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else \
	  mkdir -p build columns/web/public/jl/stepper/data/machines && \
	  cp devices/machines/*.json columns/web/public/jl/stepper/data/machines/ && \
	  JULIA="$(JULIA)" check/record_stepper_julia.sh columns/web/public/jl/stepper/data build/stepper-expected-julia; fi

check: check-devices check-js check-api check-stepper check-page check-landing check-julia-case check-julia check-stepper-julia check-bundles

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

# The Julia replay, where Julia recorded it: every run replayed by the same
# compiled JavaScript from PowerModels' recorded answers, byte for byte
# against Julia's answers; then its page in a headless browser.
check-stepper-julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else \
	  node check/stepper-replay.mjs columns/web/public/jl/stepper/data build/stepper-expected-julia Julia && \
	  cd check && npm ci --silent && cd .. && \
	  node check/stepper.mjs julia; fi

check-page:
	cd check && npm ci --silent
	node check/page.mjs

# The Julia column's network is pandapower's case30, exported once and
# committed (columns/julia/case/). Needs pandapower, not Julia.
check-julia-case:
	.venv/bin/python columns/julia/case/export.py --check

# The Julia column, where Julia runs: the analysis replayed on Julia against
# Python's recorded solver answers (byte for byte; needs check-js's
# transcript), the relays' conformance vectors generated on Julia (byte for
# byte), and the Julia API against the Python API over HTTP, the same
# requests, every field (exactly, or to a stated tolerance for the solver's
# numbers: check/julia_api.py).
check-julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else $(MAKE) --no-print-directory julia-build check-julia-replay check-julia-vectors check-julia-api; fi

check-julia-replay:
	@mkdir -p build
	@test -f build/transcript.json || .venv/bin/python check/record.py build/transcript.json
	$(JULIA) --project=columns/julia columns/julia/main.jl replay build/transcript.json devices/machines

check-julia-vectors:
	cd devices && JULIA="$(JULIA)" PUREJL="$(PUREJL)" JURIST="$(abspath $(JURIST))" ./check-julia.sh

check-julia-api:
	JULIA="$(JULIA)" .venv/bin/python check/julia_api.py

# The ready-to-run bundles: what `make` built, packed with the bundle's own
# README and start script (bundle/pack.py). Nothing is rebuilt here; the
# check below holds each archive to a fresh build of the source.
bundles: bundle-python bundle-julia

bundle-python:
	.venv/bin/python bundle/pack.py python $(VERSION) $(DIST)

bundle-julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else .venv/bin/python bundle/pack.py julia $(VERSION) $(DIST); fi

# Each archive: byte for byte what the source builds now, then unpacked
# outside the repository, set up as its README says and run on a spare port
# (bundle/check.py). The Julia one starts from an empty Julia depot, so its
# first run installs and precompiles everything: several minutes.
check-bundles: check-bundle-python check-bundle-julia

check-bundle-python: bundle-python
	cd check && npm ci --silent
	PUREPY="$(PUREPY)" .venv/bin/python bundle/check.py python $(DIST)/grid-explorer-python-$(VERSION).tar.gz

check-bundle-julia:
	@if [ -n "$(JULIA_MISSING)" ]; then $(SKIP_JULIA); else \
	  $(MAKE) --no-print-directory bundle-julia && cd check && npm ci --silent && cd .. && \
	  PUREJL="$(PUREJL)" JULIA="$(JULIA)" .venv/bin/python bundle/check.py julia $(DIST)/grid-explorer-julia-$(VERSION).tar.gz; fi

# The landing page: static, so plain file checks.
check-landing:
	node check/landing.mjs

run:
	@trap 'kill 0' INT TERM; \
	GE_API_PORT=$(API_PORT) .venv/bin/python columns/python/output-py & \
	GE_WEB_PORT=$(WEB_PORT) GE_API_PORT=$(API_PORT) node serve.mjs & \
	wait

# The same pages over the Julia API, on ports of their own so both can run
# at once: the Lab at http://localhost:$(JULIA_WEB_PORT)/lab/ once Julia has
# loaded (about half a minute: columns/julia/README.md).
run-julia:
	@trap 'kill 0' INT TERM; \
	GE_API_PORT=$(JULIA_API_PORT) $(JULIA) --project=columns/julia columns/julia/main.jl & \
	GE_WEB_PORT=$(JULIA_WEB_PORT) GE_API_PORT=$(JULIA_API_PORT) node serve.mjs & \
	wait

clean:
	rm -rf .venv columns/python/output columns/python/output-py columns/python/.spago \
	  columns/web/output columns/web/.spago columns/web/node_modules \
  columns/web/public/lab/bundle.js columns/web/public/lab/ge.css \
  columns/web/public/stepper/bundle.js columns/web/public/stepper/ge.css columns/web/public/stepper/data \
  columns/web/public/jl/stepper/data \
	  columns/node/output columns/node/.spago check/node_modules build \
	  devices/output devices/output-py devices/output-jl devices/.spago \
	  columns/julia/output columns/julia/output-jl columns/julia/.spago $(DIST)
