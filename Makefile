# jaosua-agents — Phase 0 checks. `make check` is the CI gate.
PYTHON := $(shell [ -x .venv/bin/python ] && echo .venv/bin/python || echo python3)

.PHONY: check validate test compat roundtrip parity state launchplan instructions peripherals venv clean

check: validate test compat roundtrip parity state launchplan instructions peripherals
	@echo "== all checks passed =="

venv:
	python3 -m venv .venv
	.venv/bin/pip install -q -r requirements.txt
	@echo "== venv ready =="

validate:
	@$(PYTHON) scripts/validate_config.py

test:
	@$(PYTHON) -m pytest -q tests/

compat:
	@bash tests/test_compat.sh
	@if [ -x /bin/bash ] && [ "$$(command -v bash)" != "/bin/bash" ]; then \
		echo "-- re-running compat under /bin/bash (bash 3.2 safety) --"; \
		/bin/bash tests/test_compat.sh; \
	fi

roundtrip:
	@bash tests/test_roundtrip.sh

parity:
	@bash tests/test_parity.sh

state:
	@bash tests/test_state.sh

launchplan:
	@bash tests/test_launch_plan.sh

instructions:
	@bash tests/test_instructions.sh

peripherals:
	@bash tests/test_dashboard.sh
	@bash tests/test_ratelimit.sh
	@bash tests/test_branch.sh
	@bash tests/test_ntfy.sh

clean:
	rm -rf .venv __pycache__ tests/__pycache__ scripts/__pycache__ .pytest_cache
