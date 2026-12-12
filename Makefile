.PHONY: harness test test-ui coverage ci

# The upstream standalone test programs (ios/tests/). Exit 0 = all pass.
harness:
	bash scripts/run-harnesses.sh

# Simulator for the XCTest targets; override with `make test SIM='platform=iOS Simulator,name=iPhone 17'`.
SIM ?= platform=iOS Simulator,name=iPhone 18 Pro

# Unit configuration of the Freeband test plan. A plan cannot switch a target off per configuration,
# so the UI bundle is skipped here on the command line.
test:
	cd ios && rm -rf build/Unit.xcresult && xcodegen generate && xcodebuild test -scheme Freeband -testPlan Freeband -only-test-configuration Unit -skip-testing:FreebandUITests -destination "$(SIM)" -resultBundlePath build/Unit.xcresult

# Full configuration: unit tests plus the UI tests.
test-ui:
	cd ios && rm -rf build/Full.xcresult && xcodegen generate && xcodebuild test -scheme Freeband -testPlan Freeband -only-test-configuration Full -destination "$(SIM)" -resultBundlePath build/Full.xcresult

coverage:
	@echo "make coverage: added in Task 6"; exit 1

ci:
	@echo "make ci: added in Task 3"; exit 1
