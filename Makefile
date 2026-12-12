.PHONY: harness test test-ui coverage ci

# The upstream standalone test programs (ios/tests/). Exit 0 = all pass.
harness:
	bash scripts/run-harnesses.sh

test:
	@echo "make test: added in Task 2"; exit 1

test-ui:
	@echo "make test-ui: added in Task 2"; exit 1

coverage:
	@echo "make coverage: added in Task 6"; exit 1

ci:
	@echo "make ci: added in Task 3"; exit 1
