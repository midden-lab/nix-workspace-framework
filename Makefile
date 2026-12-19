# Test and maintenance entry points — CI (.github/workflows/test.yml) runs `make test`.

.PHONY: help test check integration update

help:  ## Show this help menu
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-16s\033[0m %s\n", $$1, $$2}'

test: check integration  ## Run full test suite (check + integration)

check:  ## Pure regression suite (tests/checks.nix)
	nix flake check

integration:  ## Template onboarding + direnv end-to-end; needs a real Nix daemon
	./tests/integration.sh

update:  ## Update nixpkgs pin and run tests
	nix flake update
	$(MAKE) test
