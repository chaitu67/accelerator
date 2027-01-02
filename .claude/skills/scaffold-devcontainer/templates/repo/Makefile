# Local tasks: the checks CI's terraform-plan and security-scan workflows run. Run them in the dev
# container (.devcontainer/), where Terraform, the Databricks and AWS CLIs and Checkov are the
# pinned ones. `make check` needs no credentials. Nothing here applies: infrastructure changes
# reach real accounts only through a pull request and CI.
SHELL := bash
.DEFAULT_GOAL := check
.PHONY: help doctor fmt validate scan check login login-aws plan apply

TF := terraform -chdir=infrastructure
SCAN := .github/workflows/security-scan.yml
# Profile names for make plan, as accelerator/.env names them (AWS_PROFILE,
# DATABRICKS_WORKSPACE_PROFILE, DATABRICKS_ACCOUNT_PROFILE). Defaults match variables.tf.
AWS_PROFILE ?=
DATABRICKS_PROFILE ?= DEFAULT
DATABRICKS_ACCOUNT_PROFILE ?= ACCOUNT
DATABRICKS_HOST ?=

help: ## List the targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/'

doctor: ## Installed tools against tool-versions, and Checkov against the security scan
	@bash .devcontainer/install-tools.sh --check terraform databricks aws python; gap=$$?; \
	want=$$(sed -nE 's/^ *CHECKOV_VERSION: *"?([0-9.]+)"?.*/\1/p' $(SCAN)); \
	have=$$(checkov --version 2>/dev/null || true); \
	if [ -n "$$have" ] && [ "$$have" = "$$want" ]; then echo "  [OK]      checkov $$have (security scan $$want)"; \
	else echo "  [DRIFT]   checkov $${have:-missing}, security scan $$want"; gap=1; fi; exit $$gap

fmt: ## terraform fmt -check, as CI runs it, on the files a commit would contain
	@files=$$(cd infrastructure && git ls-files -co --exclude-standard -- '*.tf' '*.tfvars' '*.tftest.hcl' | \
	  while read -r f; do [ -f "$$f" ] && echo "$$f"; done); \
	[ -z "$$files" ] || $(TF) fmt -check $$files

validate: ## terraform validate, offline: no backend, no credentials, lock file read-only
	$(TF) init -backend=false -input=false -lockfile=readonly >/dev/null
	$(TF) validate

scan: ## Checkov's blocking gate, on the files a commit would contain
	@tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	git ls-files -z -co --exclude-standard | tar --null --ignore-failed-read -T - -cf - 2>/dev/null | tar -xf - -C "$$tmp"; \
	checks=$$(sed -nE 's/^ *CRITICAL_CHECKS: *"([^"]+)".*/\1/p' $(SCAN)); \
	cd "$$tmp" && checkov -d . --framework terraform,secrets -c "$$checks" --compact --quiet

check: fmt validate scan ## fmt + validate + scan: what CI checks before a reviewer sees the plan

login: ## On the host: Databricks login, make login HOST=https://<workspace-host> or ACCOUNT_ID=<id>
	@bash .devcontainer/databricks-login.sh "$(HOST)" "$(ACCOUNT_ID)" "$(PROFILE)"

login-aws: ## In the container: AWS SSO login by device code, make login-aws AWS_PROFILE=<profile>
	@bash .devcontainer/aws-login.sh "$(AWS_PROFILE)"

plan: ## Read-only plan against the real state (-lock=false); needs login and login-aws
	@[ -n "$(AWS_PROFILE)" ] || { echo "usage: make plan AWS_PROFILE=<profile> [DATABRICKS_HOST=...]" >&2; exit 2; }
	AWS_PROFILE=$(AWS_PROFILE) $(TF) init -input=false -lockfile=readonly >/dev/null
	AWS_PROFILE=$(AWS_PROFILE) $(TF) plan -input=false -lock=false \
	  -var=aws_profile=$(AWS_PROFILE) \
	  -var=databricks_profile=$(DATABRICKS_PROFILE) \
	  -var=databricks_account_profile=$(DATABRICKS_ACCOUNT_PROFILE) \
	  $(if $(DATABRICKS_HOST),-var=databricks_host=$(DATABRICKS_HOST))

apply: ## Refuses: changes reach real infrastructure only through a pull request and CI
	@echo "No local apply. Open a pull request; CI plans it and applies after merge and approval." >&2; exit 1
