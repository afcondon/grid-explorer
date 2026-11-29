# Grid Explorer: one command builds it from source.
#
#   make          the Python environment, the API (PureScript -> Python) and the page
#   make check    the API against its native reference, then the page in a headless browser
#   make run      both processes in the foreground, on the ports below
#
# Nothing built is committed. purepy comes from a Pythia checkout: by default
# the sibling one, built there with `stack build`.

PYTHIA   ?= ../../purescript-backends/purescript-python
PUREPY   ?= stack exec --stack-yaml $(abspath $(PYTHIA))/stack.yaml purepy --
API_PORT ?= 3033
WEB_PORT ?= 3034

.PHONY: all env api web check check-api check-page run clean

all: env api web

env:
	uv sync --frozen

api:
	cd columns/python && spago build
	cd columns/python && rm -rf output-py && $(PUREPY) output output-py
	@git -C $(PYTHIA) rev-parse HEAD > columns/python/output-py/PUREPY_REVISION 2>/dev/null || true

web:
	cd columns/web && npm ci --silent
	cd columns/web && spago bundle

check: check-api check-page

check-api:
	.venv/bin/python native/compare.py
	.venv/bin/python native/compare.py --sweep
	.venv/bin/python native/compare.py --check-independence
	.venv/bin/python check/api.py

check-page:
	cd check && npm ci --silent
	node check/page.mjs

run:
	@trap 'kill 0' INT TERM; \
	GE_API_PORT=$(API_PORT) .venv/bin/python columns/python/output-py & \
	GE_WEB_PORT=$(WEB_PORT) GE_API_PORT=$(API_PORT) node serve.mjs & \
	wait

clean:
	rm -rf .venv columns/python/output columns/python/output-py columns/python/.spago \
	  columns/web/output columns/web/.spago columns/web/node_modules columns/web/public/bundle.js \
	  check/node_modules
