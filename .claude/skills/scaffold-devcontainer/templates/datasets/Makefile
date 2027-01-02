# Local tasks: the same commands CI's validate job runs. Run them in the dev container
# (.devcontainer/), where Python, Java, the Databricks CLI and the packages are the pinned ones;
# on a laptop they run with whatever is installed (Spark tests skip without Java unless
# REQUIRE_SPARK is set, as it is in the container).
PYTHON ?= python3
.DEFAULT_GOAL := check
.PHONY: help doctor install lint test check login bundle-validate deploy-personal

help: ## List the targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/'

doctor: ## Installed tools against tool-versions
	@bash .devcontainer/install-tools.sh --check python java databricks

install: ## The repo itself, editable (its packages come from requirements-dev.txt)
	$(PYTHON) -m pip install --quiet --no-deps -e .

lint: ## Compile, and check every contract against the dataset standard
	$(PYTHON) -m compileall -q src scripts
	$(PYTHON) scripts/check_contracts.py

test: ## Unit tests, local Spark included
	$(PYTHON) -m pytest -q

check: lint test ## lint + test: CI's validate job without the bundle step

login: ## On the host: Databricks login for the container, make login HOST=https://<workspace-host>
	@bash .devcontainer/databricks-login.sh "$(HOST)" "$(ACCOUNT_ID)" "$(PROFILE)"

bundle-validate: ## Validate the bundle for your personal target (needs make login)
	databricks bundle validate -t personal

deploy-personal: ## Deploy your own copy: names prefixed, triggers paused (needs make login)
	databricks bundle deploy -t personal
